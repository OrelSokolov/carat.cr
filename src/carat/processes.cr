# Запущенные процессы по образу (exe): guard перед update поверх работающего
# бинарника. С §1 замена файлов безопасна (.old-переименование), guard
# нужен, чтобы старый процесс не жил дальше со сдвинутыми файлами и чтобы
# пользователь решал явно — молчаливый kill недопустим (редактор с
# несохранёнными буферами). Только детект + ошибка, никакого --kill.

module Carat
  module Processes
    record Running, pid : Int32, path : String

    # Запущенные процессы, чей образ — один из путей (сравнение по realpath
    # и по сырому пути: macOS запускает через то, что написали, Linux даёт
    # реальный путь через /proc). Собственный exe исключается — иначе
    # `carat self update` заблокирует сам себя.
    def self.running(paths : Array(String)) : Array(Running)
      wanted = paths.flat_map { |p| [p, real(p)].compact.uniq }
      return [] of Running if wanted.empty?
      me = Process.executable_path.try { |p| real(p) }
      found = {} of Int32 => Running
      {% if flag?(:windows) %}
        # $_.Path бросает на protected-процессах — SilentlyContinue
        quoted = paths.map { |p| "'#{p.gsub("/", "\\").gsub('\'', "''")}'" }
        script = "$paths = @(" + quoted.join(",") + "); " \
                                                    "Get-Process -ErrorAction SilentlyContinue | Where-Object { $paths -contains $_.Path } | " \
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
      {% elsif flag?(:darwin) %}
        buf = IO::Memory.new
        if Process.run("ps", ["-axo", "pid=,comm="], output: buf, error: Process::Redirect::Inherit).success?
          buf.to_s.each_line do |line|
            pid, _, comm = line.strip.partition(' ')
            next unless p = pid.to_i?
            next unless wanted.any? { |w| w == comm || real(comm) == w }
            next if me && real(comm) == me
            found[p] ||= Running.new(p, comm)
          end
        end
      {% else %}
        Dir.glob("/proc/[0-9]*/exe").each do |link|
          next unless p = File.basename(File.dirname(link)).to_i?
          exe = File.readlink(link) rescue next
          next unless wanted.includes?(exe) || real(exe).try { |r| wanted.includes?(r) }
          next if me && real(exe) == me
          found[p] ||= Running.new(p, exe)
        end
      {% end %}
      found.values
    end

    # Guard до сборки (после stage/promote — падать раньше дорогой сборки):
    # бинарники шарда (bin_dir, каталог шарда, app-каталог) запущены —
    # Error со списком PID. only-режим и `carat self` не затронуты.
    def self.guard(meta : ShardMeta, bin_dir : String, shard_bin_dir : String?) : Nil
      paths = meta.binaries.specs.flat_map do |spec|
        name = Carat.bin_artifact_name(spec.name)
        [File.join(bin_dir, name), shard_bin_dir.try { |d| File.join(d, name) },
         File.join(Paths.apps_dir, spec.name, "bin", name)]
      end.compact
      running = running(paths)
      return if running.empty?
      list = running.map { |r| "#{File.basename(r.path)} (PID #{r.pid})" }.uniq.join(", ")
      raise Error.new("#{list} is running: close it and rerun")
    end

    private def self.real(path : String) : String?
      File.realpath(path)
    rescue File::Error | IO::Error
      nil
    end
  end
end
