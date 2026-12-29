# Запущенные процессы по образу (exe): guard перед update поверх работающего
# бинарника. Только Windows: там запущенный exe не заменить (ACCESS_DENIED,
# LNK1201 на .pdb), старый процесс живёт дальше с переименованными файлами,
# и пользователь должен решить явно. На Unix replace_file делает атомарный
# rename — старый процесс держит старый inode и продолжает работать, guard
# не нужен. Молчаливый kill недопустим (редактор с несохранёнными
# буферами): только детект + ошибка, никакого --kill.

module Carat
  module Processes
    record Running, pid : Int32, path : String

    # Запущенные процессы, чей образ — один из путей (Windows: PowerShell
    # Get-Process по $_.Path). Собственный exe исключается — иначе
    # `carat self update` заблокирует сам себя.
    def self.running(paths : Array(String)) : Array(Running)
      return [] of Running if paths.empty?
      me = Process.executable_path.try { |p| real(p) }
      found = {} of Int32 => Running
      # $_.Path бросает на protected-процессах — SilentlyContinue
      quoted = paths.map { |p| "'#{p.gsub("/", "\\").gsub('\'', "''")}'" }
      script = "$paths = @(" + quoted.join(",") + "); " +
               "Get-Process -ErrorAction SilentlyContinue | Where-Object { $paths -contains $_.Path } | " +
               "ForEach-Object { \"$($_.Id)`t$($_.Path)\" }"
      buf = IO::Memory.new
      if Process.run("powershell", ["-NoProfile", "-Command", script], output: buf, error: Process::Redirect::Inherit).success?
        buf.to_s.each_line do |line|
          pid, _, path = line.strip.partition('\t')
          next unless p = pid.to_i?
          next if me && real(path) == me
          found[p] ||= Running.new(p, path)
        end
      end
      found.values
    end

    # Guard до сборки (после stage/promote — падать раньше дорогой сборки),
    # только на Windows (на Unix — no-op, см. шапку файла): бинарники шарда
    # (bin_dir, каталог шарда, app-каталог) запущены — Error со списком PID.
    # only-режим и `carat self` не затронуты.
    def self.guard(meta : ShardMeta, bin_dir : String, shard_bin_dir : String?) : Nil
      {% if flag?(:windows) %}
        paths = meta.binaries.specs.flat_map do |spec|
          name = Carat.bin_artifact_name(spec.name)
          [File.join(bin_dir, name), shard_bin_dir.try { |d| File.join(d, name) },
           File.join(Paths.apps_dir, spec.name, "bin", name)]
        end.compact
        running = running(paths)
        return if running.empty?
        list = running.map { |r| "#{File.basename(r.path)} (PID #{r.pid})" }.uniq.join(", ")
        raise Error.new("#{list} is running: close it and rerun")
      {% end %}
    end

    private def self.real(path : String) : String?
      File.realpath(path)
    rescue File::Error | IO::Error
      nil
    end
  end
end
