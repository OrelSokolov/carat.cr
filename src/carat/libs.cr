# Динамические библиотеки бинарника (`libs:` в shard.yml). Два вида, и
# carat обращается с ними по-разному; третьего нет:
#
#   system — должна стоять в системе ДО установки. Проверяется тем же
#            способом, каким её будет грузить приложение (dlopen /
#            LoadLibraryW), до клонирования зависимостей и сборки. Нет —
#            Error, ничего не ставится.
#   ship   — файл шарда, кладётся РЯДОМ с бинарником. Каталог запуска =
#            каталог установки: на Windows каталог exe — первый в поиске
#            DLL, на Unix carat вшивает rpath к каталогу бинарника.
#
# Бинарник с ship живёт в собственном каталоге шарда (shards/<name>/bin),
# а не в carat/bin — иначе DLL разных шардов коллидировали бы по имени.
# Запись в PATH: Unix — symlink в carat/bin (ld.so/dyld резолвят реальный
# путь, rpath ведёт в каталог с библиотеками); Windows — symlink не
# помогает (лоадер ищет относительно пути запуска) и требует прав, поэтому
# каталог шарда добавляется в PATH (User; Machine для --system).

module Carat
  {% if flag?(:windows) %}
    # Пробный загрузчик для libs.system (kernel32, всегда слинкован).
    lib LibDll
      fun load_library = LoadLibraryW(name : UInt16*) : Void*
      fun free_library = FreeLibrary(h : Void*) : Int32
    end
  {% end %}

  module Libs
    # ------------------------------------------------------------------
    # shard.yml
    # ------------------------------------------------------------------

    # Есть ли у бинарника ship-записи под эту ОС — решает раскладку.
    def self.shipped?(spec : ShardMeta::BinarySpec, os : String = Carat.os_family) : Bool
      !ship_list(spec, os).empty?
    end

    # Записи `ship:` под текущую ОС — три вида:
    #   ext/foo.dll   путь  — файл шарда, копируется рядом с бинарником;
    #                       отсутствует — ошибка автора, install падает
    #   ext/*foo*     глоб  — файлы шарда, может не совпасть ничего
    #                       (опциональная библиотека)
    #   sqlite3.dll   имя   — ТРЕБОВАНИЕ: файл обязан оказаться рядом с
    #                       бинарником. Его производит не шард, а сборка
    #                       (crystal copy_dlls на Windows) или prebuilt-архив;
    #                       carat проверяет это после укладки (requirements).
    def self.ship_list(spec : ShardMeta::BinarySpec, os : String = Carat.os_family) : Array(String)
      Carat.select_flag_list(spec.libs.try(&.ship), os)
    end

    # Запись только именем (без пути и глоба) — требование к результату
    # сборки, а не файл шарда.
    def self.requirement?(entry : String) : Bool
      !entry.includes?('/') && !entry.includes?('*') && !entry.includes?('?')
    end

    # Файлы шарда из `ship:` (путь/глоб) под текущую ОС: абсолютные пути от
    # корня шарда, глобы раскрыты. Явно указанный файл не найден — ошибка
    # автора, install падает. Записи-требования (имя) здесь не участвуют —
    # их проверяет requirements после сборки.
    def self.ship_files(spec : ShardMeta::BinarySpec, dir : String,
                        os : String = Carat.os_family) : Array(String)
      files = [] of String
      ship_list(spec, os).each do |entry|
        next if requirement?(entry)
        path = File.join(dir, entry)
        if entry.includes?('*') || entry.includes?('?')
          files.concat(Dir.glob(path).select { |p| File.file?(p) }.sort)
        elsif File.file?(path)
          files << path
        else
          raise Error.new("#{spec.name}: libs.ship file not found: #{entry}")
        end
      end
      files
    end

    # Имена, которые обязаны лежать рядом с бинарником после установки:
    # basename каждой неглобовой записи ship (и путей, и требований).
    def self.requirements(spec : ShardMeta::BinarySpec, os : String = Carat.os_family) : Array(String)
      ship_list(spec, os).reject { |e| e.includes?('*') || e.includes?('?') }.map { |e| File.basename(e) }
    end

    # Отсутствующие среди companions требования — проверка ДО укладки:
    # неудовлетворённое объявление не должно трогать каталог назначения.
    def self.unmet(spec : ShardMeta::BinarySpec, companions : Array(String),
                   os : String = Carat.os_family) : Array(String)
      provided = companions.map { |c| File.basename(c).downcase }
      requirements(spec, os).reject { |n| provided.includes?(n.downcase) }
    end

    # Имя файла — динамическая библиотека (любой платформы).
    def self.library?(name : String) : Bool
      down = name.downcase
      down.ends_with?(".dll") || down.ends_with?(".dylib") || !!(down =~ /\.so(\.\d+)*$/)
    end

    # ------------------------------------------------------------------
    # system: проверка до установки
    # ------------------------------------------------------------------

    # Каждая `libs.system` под текущую ОС должна грузиться. Отсутствующая —
    # Error с указанием, где объявлено: ставить пакет без неё бессмысленно.
    def self.check_system(meta : ShardMeta, os : String = Carat.os_family) : Nil
      (meta.binaries.specs + meta.examples.specs).each do |spec|
        Carat.select_flag_list(spec.libs.try(&.system), os).each do |name|
          next unless failure = probe(name)
          raise Error.new("#{meta.name}: binary #{spec.name} requires system library #{name}" \
                          " — install it first (shard.yml: binaries.#{spec.name}.libs.system.#{os})" \
                          "#{failure.empty? ? "" : "\n  loader: #{failure}"}")
        end
      end
    end

    # Голое имя дополняется именем, принятым на платформе: `sqlite3` →
    # sqlite3.dll / libsqlite3.dylib / libsqlite3.so. Имя с расширением
    # (soname, libsqlite3.so.0) проверяется как есть.
    private def self.candidates(name : String) : Array(String)
      return [name] if name.includes?('.') || name.includes?('/')
      platform = {% if flag?(:windows) %}
                   "#{name}.dll"
                 {% elsif flag?(:darwin) %}
                   "lib#{name}.dylib"
                 {% else %}
                   "lib#{name}.so"
                 {% end %}
      [name, platform]
    end

    # Пробуем загрузить ровно так, как будет грузить приложение: поиск
    # идёт по тем же правилам (каталоги системы, ld.so cache, PATH на
    # Windows), а не по угаданным каталогам. Библиотека сразу
    # выгружается. nil — грузится; иначе — объяснение лоадера (dlerror:
    # где искал; Windows — код ошибки GetLastError).
    def self.probe(name : String) : String?
      failure = nil
      candidates(name).each do |candidate|
        {% if flag?(:windows) %}
          handle = LibDll.load_library(candidate.to_utf16)
          unless handle.null?
            LibDll.free_library(handle)
            return nil
          end
          failure = "LoadLibraryW failed (GetLastError #{LibC.GetLastError})"
        {% else %}
          handle = LibC.dlopen(candidate, LibC::RTLD_LAZY)
          unless handle.null?
            LibC.dlclose(handle)
            return nil
          end
          msg = LibC.dlerror
          failure = msg.null? ? "dlopen failed" : String.new(msg).strip
        {% end %}
      end
      failure
    end

    # ------------------------------------------------------------------
    # Раскладка
    # ------------------------------------------------------------------

    # Где бинарник лежит после установки: сначала каталог шарда, затем
    # общий out_dir (так его находят Apps/Remover/guard независимо от
    # того, как он туда попал — сборкой или prebuilt).
    def self.binary_path(spec : ShardMeta::BinarySpec, out_dir : String,
                         shard_bin_dir : String?) : String
      name = Carat.bin_artifact_name(spec.name)
      if d = shard_bin_dir
        isolated = File.join(d, name)
        return isolated if File.exists?(isolated) || File.symlink?(isolated)
      end
      File.join(out_dir, name)
    end

    # Укладка exe + компаньонов в каталог назначения с replace-танцем на
    # каждый файл (запущенный образ на Windows нельзя удалить, но можно
    # переименовать — см. Carat.replace_file), symlink в out_dir на Unix.
    # isolated: бинарник с библиотеками → каталог шарда (shard_bin_dir;
    # nil — project/deploy, всё в out_dir: один проект, коллизий нет).
    # isolated=false при shard_bin_dir: бинарник вернулся в общий каталог
    # (ship исчез в новой версии) — старый symlink снимается.
    # Возвращает путь exe.
    def self.place(exe : String, companions : Array(String), spec : ShardMeta::BinarySpec,
                   out_dir : String, shard_bin_dir : String?, warn_overwrite : Bool,
                   isolated : Bool = shipped?(spec)) : String
      dest = shard_bin_dir && isolated ? shard_bin_dir : out_dir
      # Рассинхрон объявления и результата не молчит: каждое требование
      # (запись ship именем, например sqlite3.dll) обязано быть среди
      # компаньонов — его производит copy_dlls или release-архив.
      missing = unmet(spec, companions)
      unless missing.empty?
        raise Error.new("#{spec.name}: libs.ship requires #{missing.join(", ")} next to the binary," \
                        " but nothing provided it — crystal's copy_dlls (link-time DLL) or the" \
                        " release archive must (shard.yml: binaries.#{spec.name}.libs.ship)")
      end
      Dir.mkdir_p(dest)
      target = File.join(dest, Carat.bin_artifact_name(spec.name))
      link = File.join(out_dir, Carat.bin_artifact_name(spec.name))
      overwritten = File.exists?(target) || File.symlink?(target)
      Carat.warning("WARNING: OVERWRITING WITH NEW BINARY: #{target}") if overwritten && warn_overwrite
      {% unless flag?(:windows) %}
        # rename/cp поверх symlink'а залили бы файл в каталог шарда
        File.delete(link) if File.symlink?(link)
      {% end %}
      Carat.replace_file(exe, target)
      companions.each { |c| Carat.replace_file(c, File.join(dest, File.basename(c))) }
      {% unless flag?(:windows) %}
        if dest != out_dir
          File.symlink(target, link)
        end
      {% end %}
      target
    end

    # Windows: link-time DLL, которые crystal (copy_dlls) положил рядом с
    # exe в staging — тоже ship: и записанные именем-требованием
    # (sqlite3.dll), и необъявленные. dlopen-библиотеки так не появляются:
    # их автор перечисляет путём из шарда.
    {% if flag?(:windows) %}
      def self.auto_dlls(staging : String, declared : Array(String)) : Array(String)
        have = declared.map { |p| File.basename(p).downcase }
        Dir.children(staging).select do |f|
          f.downcase.ends_with?(".dll") && !have.includes?(f.downcase)
        end.sort.map do |f|
          puts "  ship (auto): #{f}"
          File.join(staging, f)
        end
      end
    {% else %}
      def self.auto_dlls(staging : String, declared : Array(String)) : Array(String)
        [] of String
      end
    {% end %}

    # Библиотеки, лежащие рядом с бинарником (после place).
    def self.companions_of(exe : String) : Array(String)
      dir = File.dirname(exe)
      return [] of String unless Dir.exists?(dir)
      Dir.children(dir).select { |f| library?(f) && File.file?(File.join(dir, f)) }.sort.map { |f| File.join(dir, f) }
    end

    # Копия компаньонов рядом с другим бинарником (app-каталог, .app) —
    # копия, не перенос: каталог шарда остаётся цельным для остальных
    # бинарников шарда.
    def self.copy_companions(src_exe : String, dst_exe : String) : Nil
      dst = File.dirname(dst_exe)
      companions_of(src_exe).each { |c| FileUtils.cp(c, File.join(dst, File.basename(c))) }
    end

    # После сборки/prebuilt: каталог шарда в PATH (Windows), если там
    # остались бинарники на PATH; снести каталог, если он опустел (ship
    # исчез у всех в новой версии). Решение — по факту файлов, а не по
    # libs.ship: prebuilt приносит библиотеки и без объявления.
    def self.finalize(meta : ShardMeta, shard_bin_dir : String?, machine : Bool) : Nil
      return unless shard_bin_dir
      placed = ->(s : ShardMeta::BinarySpec) { File.exists?(File.join(shard_bin_dir, Carat.bin_artifact_name(s.name))) }
      {% if flag?(:windows) %}
        if meta.binaries.specs.any? { |s| s.launchers.terminal? && placed.call(s) }
          register_path(shard_bin_dir, machine)
        end
      {% end %}
      return if (meta.binaries.specs + meta.examples.specs).any? { |s| placed.call(s) }
      return unless Dir.exists?(shard_bin_dir)
      FileUtils.rm_rf(shard_bin_dir)
      {% if flag?(:windows) %}
        unregister_path(shard_bin_dir, machine)
      {% end %}
    end

    # carat remove: каталог шарда (в --system он вне shards/<name>/),
    # PATH-запись Windows.
    def self.remove(shard_bin_dir : String?, machine : Bool) : Nil
      return unless shard_bin_dir
      {% if flag?(:windows) %}
        unregister_path(shard_bin_dir, machine)
      {% end %}
      FileUtils.rm_rf(shard_bin_dir) if Dir.exists?(shard_bin_dir)
    end

    # ------------------------------------------------------------------
    # Windows: каталог шарда в PATH (идемпотентно, тем же скриптом, что и
    # carat/bin в rake install / --system)
    # ------------------------------------------------------------------

    {% if flag?(:windows) %}
      def self.register_path(dir : String, machine : Bool = false) : Nil
        if Carat.shell.run("powershell", ["-NoProfile", "-Command", path_script(dir, machine, add: true)], nil)
          ENV["PATH"] = "#{ENV["PATH"]?};#{dir}"
          puts "PATH: #{dir} is on the #{machine ? "system" : "user"} PATH (new shells; restart your terminal)"
        else
          Carat.warning("WARNING: could not add #{dir} to the PATH — add it manually")
        end
      end

      def self.unregister_path(dir : String, machine : Bool = false) : Nil
        unless Carat.shell.run("powershell", ["-NoProfile", "-Command", path_script(dir, machine, add: false)], nil)
          Carat.warning("WARNING: could not remove #{dir} from the PATH — remove it manually")
        end
      end

      # Скрипт читает PATH нужного scope, вырезает каталог (сравнение без
      # регистра и хвостового '\'), при add — дописывает в конец, если его
      # не было. Пустые записи не теряются молча: их отфильтровывает -split.
      private def self.path_script(dir : String, machine : Bool, add : Bool) : String
        scope = machine ? "Machine" : "User"
        [
          "$dir = '#{dir.gsub("/", "\\").gsub('\'', "''")}'",
          "$scope = '#{scope}'",
          "$path = [Environment]::GetEnvironmentVariable('Path', $scope)",
          "if ($null -eq $path) { $path = '' }",
          "$parts = @($path -split ';' | Where-Object { $_ -and ($_.TrimEnd('\') -ine $dir.TrimEnd('\')) })",
          "$has = @($path -split ';' | Where-Object { $_ -and ($_.TrimEnd('\') -ieq $dir.TrimEnd('\')) }).Count -gt 0",
          add ? "if (-not $has) { [Environment]::SetEnvironmentVariable('Path', (($parts + $dir) -join ';'), $scope) }" : nil,
          add ? nil : "if ($has) { [Environment]::SetEnvironmentVariable('Path', ($parts -join ';'), $scope) }",
        ].compact.join("\n")
      end
    {% end %}
  end
end
