# Сборка binaries:/examples:: селекторы флагов по ОС, флаги из
# зависимостей (lib/**/shard.yml), prebuild-шаги, валидация артефактов
# по magic bytes, проверка записываемости каталога, shards install
# зависимостей глобальной установки.

module Carat
  # OS family for the binaries: selectors; "macos" is an alias of "darwin".
  def self.os_family : String
    {% if flag?(:windows) %}
      "windows"
    {% elsif flag?(:darwin) %}
      "darwin"
    {% else %}
      "linux"
    {% end %}
  end

  # Имя артефакта в bin-каталоге: на Windows — с ".exe" (cmd резолвит
  # команды через PATHEXT; файл без расширения с PATH не запускается,
  # а при наличии устаревшего name.exe ещё и молча им проигрывает).
  def self.bin_artifact_name(name : String) : String
    {% if flag?(:windows) %}
      "#{name}.exe"
    {% else %}
      name
    {% end %}
  end

  # A flags:/link_flags: value: a plain list applies to every OS; a mapping
  # selects by OS family — exact match, then alias (macos for darwin),
  # then "*"; first hit wins.
  def self.select_flag_list(node : YAML::Any?, os : String = os_family) : Array(String)
    return [] of String if node.nil?
    case node.raw
    when Array
      node.as_a.map &.to_s
    when Hash
      selected = node[os]?
      selected = node["macos"]? if selected.nil? && os == "darwin"
      selected = node["*"]? if selected.nil?
      selected.try(&.as_a?).try(&.map &.to_s) || [] of String
    else
      [] of String
    end
  end

  # Рекурсивный сбор флагов сборки из зависимостей: библиотека (например,
  # C-привязка) может объявить top-level flags:/link_flags: в своём
  # shard.yml — carat подхватывает их при сборке бинарников любого шарда,
  # который от неё зависит. Источник — lib/**/shard.yml (после shards
  # install; у глобальной установки lib/ появляется через prebuild).
  # Glob не следует симлинкам — циклов в раскладке shards не будет.
  def self.collect_dep_flags(dir : String, os : String) : {Array(String), Array(String)}
    flags = [] of String
    link_flags = [] of String
    Dir.glob(File.join(dir, "lib", "**", "shard.yml")).sort.each do |path|
      doc = YAML.parse(File.read(path)) rescue next
      flags.concat(select_flag_list(doc["flags"]?, os))
      link_flags.concat(select_flag_list(doc["link_flags"]?, os))
    end
    {flags, link_flags}
  end

  # prebuild: строка ИЛИ per-OS селектор с теми же правилами, что у
  # flags:/link_flags: (точный os, алиас macos для darwin, потом "*";
  # первое совпадение). Зачем: пребилд — нативный шаг, и он часто разный
  # по ОС: unix-хост запускает shell-команду, Windows-хост без bash —
  # нативный .bat, и всё это живёт в одном shard.yml.
  def self.select_prebuild(node : YAML::Any?, os : String = os_family) : String?
    return nil if node.nil?
    case node.raw
    when String then node.as_s?
    when Hash
      selected = node[os]?
      selected = node["macos"]? if selected.nil? && os == "darwin"
      selected = node["*"]? if selected.nil?
      selected.try(&.as_s?)
    else nil
    end
  end

  # ------------------------------------------------------------------
  # Ядро: валидация артефактов по magic bytes
  # ------------------------------------------------------------------

  module Artifact
    MACHO_MAGICS = [
      Bytes[0xFE, 0xED, 0xFA, 0xCE], # Mach-O 32 BE
      Bytes[0xFE, 0xED, 0xFA, 0xCF], # Mach-O 64 BE
      Bytes[0xCE, 0xFA, 0xED, 0xFE], # Mach-O 32 LE
      Bytes[0xCF, 0xFA, 0xED, 0xFE], # Mach-O 64 LE
    ]

    def self.binary?(path : String) : Bool
      File.open(path) do |f|
        buf = Bytes.new(4)
        n = f.read(buf)
        return false if n < 2
        return true if n >= 4 && buf[0] == 0x7F && buf[1] == 0x45 && buf[2] == 0x4C && buf[3] == 0x46 # ELF
        return true if buf[0] == 0x4D && buf[1] == 0x5A                                               # MZ (PE)
        n >= 4 && MACHO_MAGICS.any? { |m| m == buf[0, 4] }
      end
    end
  end

  # ------------------------------------------------------------------
  # Ядро: сборка binaries
  # ------------------------------------------------------------------

  # mold (and some ld setups) do not open relative paths from --link-flags:
  # a relative archive/dir reference is rewritten against the shard root —
  # only when it actually exists there (real file/dir, not a random flag).
  private def self.absolutize_link_flags(flags : Array(String), dir : String) : Array(String)
    flags.map do |flag|
      prefix = {"-L" => 2, "/LIBPATH:" => 9}.find { |p, _| flag.starts_with?(p) }
      if prefix
        p, n = prefix
        rest = flag[n..]
        File.directory?(File.join(dir, rest)) && !Path[rest].absolute? ? p + File.expand_path(rest, dir) : flag
      elsif !Path[flag].absolute? && File.file?(File.join(dir, flag))
        File.expand_path(flag, dir)
      else
        flag
      end
    end
  end

  # Uniq по группам «флаг + значения», а не по отдельным токенам: пара
  # "-framework CoreAudio" — единая единица, поэлементный uniq выкинул бы
  # повторный токен "-framework" и clang принял бы имя фреймворка за входной
  # файл ("no such file or directory: 'AudioToolbox'"). Позиционный токен
  # (без ведущего "-") — самостоятельная группа (архивы/.lib дедуплицируются
  # поодиночке, как и раньше). Ключ дедупликации — вся группа целиком,
  # порядок сохраняется.
  def self.uniq_link_flags(flags : Array(String)) : Array(String)
    seen = Set(String).new
    result = [] of String
    i = 0
    while i < flags.size
      if flags[i].starts_with?('-')
        # Флаг glue'ит следующие за ним значения (токены без "-").
        group = [flags[i]]
        i += 1
        while i < flags.size && !flags[i].starts_with?('-')
          group << flags[i]
          i += 1
        end
      else
        group = [flags[i]]
        i += 1
      end
      key = group.join(' ')
      unless seen.includes?(key)
        seen << key
        result.concat(group)
      end
    end
    result
  end


  # Проверка записываемости каталога ДО клонирования и release-сборки:
  # probe-файл создаётся и удаляется. На Unix прикладная ошибка — EACCES
  # от mkdir или File.write; обе проходят как File::Error/Errno.
  def self.check_writable_dir(dir : String) : Nil
    begin
      Dir.mkdir_p(dir)
      probe = File.join(dir, ".carat-probe-#{Random::Secure.hex(4)}")
      File.write(probe, "")
      File.delete(probe)
    rescue e : File::Error
      hint = {% if flag?(:windows) %}
               "run your terminal as Administrator"
             {% else %}
               "rerun with sudo, or install without --system"
             {% end %}
      raise Error.new("no write permission for #{dir} (#{e.message}) — #{hint}")
    end
  end

  # A globally installed shard builds with `crystal build` directly, and
  # the compiler resolves bare requires from the project's lib/ — so the
  # dependency resolution the project mode delegates to `shards install`
  # must run here too: once, in the stored copy, before the first binary
  # is built. Dep-free shards skip it (nothing to resolve).
  def self.install_dependencies(meta : ShardMeta, dir : String) : Nil
    return unless meta.has_dependencies?
    unless shell.which("shards")
      raise Error.new("shards not found in PATH — needed to install dependencies of #{meta.name}")
    end
    puts "Installing dependencies of #{meta.name} (shards install)..."
    unless shell.run("shards", ["install"], dir)
      raise Error.new("shards install failed for #{meta.name}")
    end
  end

  # release=true → `--release` (= -O3 --single-module); release=false —
  # dev-режим: обычный `crystal build` без оптимизаций (быстрый кодоген).
  # warn_overwrite=false для проектной установки: перезапись ./.carat/bin —
  # нормальный цикл пересборки, WARNING только для глобальных каталогов,
  # где он защищает PATH от тихой подмены.
  # version — версия, вшиваемая в сборку: имя релизного тега для теговой
  # установки (как CI вшивает в релизы), identity (version+git.commit.<sha>)
  # для HEAD, version из shard.yml для локального каталога. Прокидывается
  # в окружение `crystal build` как SHARD_VERSION, чтобы шард мог вшить свою
  # версию в бинарник на этапе компиляции ({{ env("SHARD_VERSION") }}).
  # Общий prebuild секции — `all: prebuild:` в binaries:/examples:
  # (см. ShardMeta::Section): один раз, а не по разу на каждый бинарник.
  # shard_bin_dir — каталог шарда для бинарников с libs.ship (глобальная
  # установка); nil — project/deploy: всё в out_dir (см. Libs.dest_dir).
  def self.build_binaries(meta : ShardMeta, dir : String, bin_dir : String,
                          release : Bool = true, warn_overwrite : Bool = true,
                          version : String? = nil, shard_bin_dir : String? = nil) : Array(String)
    if meta.binaries.empty?
      raise Error.new("#{meta.name}: no binaries: entry in shard.yml — nothing to build")
    end
    build_specs(meta, meta.binaries, dir, bin_dir, release, warn_overwrite, version, shard_bin_dir)
  end

  # The optional examples: section — same build pipeline as binaries:, but
  # only built with --with-examples (never on a plain `carat install`).
  def self.build_examples(meta : ShardMeta, dir : String, examples_dir : String,
                          release : Bool = true, warn_overwrite : Bool = true,
                          version : String? = nil, shard_bin_dir : String? = nil) : Array(String)
    build_specs(meta, meta.examples, dir, examples_dir, release, warn_overwrite, version, shard_bin_dir)
  end

  private def self.build_specs(meta : ShardMeta, section : ShardMeta::Section,
                               dir : String, out_dir : String, release : Bool,
                               warn_overwrite : Bool, version : String?,
                               shard_bin_dir : String?) : Array(String)
    unless shell.which("crystal")
      raise Error.new("crystal compiler not found in PATH")
    end
    Dir.mkdir_p(out_dir)
    os = os_family
    dep_flags, dep_link_flags = collect_dep_flags(dir, os)
    unless dep_flags.empty? && dep_link_flags.empty?
      puts "Dep flags (lib/, uniq): flags=#{dep_flags.uniq.inspect} link_flags=#{uniq_link_flags(dep_link_flags).inspect}"
    end
    # `all: prebuild:` — общий шаг секции, один раз до сборки бинарников.
    if all_node = section.all.try &.prebuild
      if all_prebuild = select_prebuild(all_node, os)
        puts "Prebuild (all): #{all_prebuild}"
        unless shell.run_command(all_prebuild, dir)
          raise Error.new("prebuild failed: #{all_prebuild}")
        end
      end
    end
    specs = section.specs
    # Проверка main-файлов до любых сборок: падать быстрее, чем через
    # N-й бинарник в очереди пула.
    specs.each do |bin|
      unless File.exists?(File.join(dir, bin.main))
        raise Error.new("#{meta.name}: main for binary #{bin.name} not found: #{bin.main}")
      end
    end
    # Побайнарные prebuild (ключ `each:` / собственный) — ДО пула:
    # это нативные шаги (rake/make) с инкрементальным состоянием, не
    # безопасным под конкурентным запуском.
    specs.each do |bin|
      if prebuild = select_prebuild(bin.prebuild, os)
        puts "Prebuild (#{bin.name}): #{prebuild}"
        unless shell.run_command(prebuild, dir)
          raise Error.new("prebuild failed for #{bin.name}: #{prebuild}")
        end
      end
    end
    jobs = specs.map do |bin|
      build = ->(env : Hash(String, String)) {
        build_one(meta, bin, dir, out_dir, release, warn_overwrite,
          os, dep_flags, dep_link_flags, version, env, shard_bin_dir)
      }
      BuildPool::Job.new(bin.name, build)
    end
    BuildPool.new(dir, jobs).run
    specs.map { |bin| Libs.binary_path(bin, out_dir, shard_bin_dir) }
  end

  # Замена файла в каталоге назначения. Windows: запущенный exe нельзя
  # удалить (ACCESS_DENIED), но можно переименовать — иначе carat self
  # update не заменит сам себя; копия, а не rename — tmp и --system-каталог
  # могут быть на разных устройствах. Unix: rename атомарен на одной ФС,
  # через границу — копия через .new.
  def self.replace_file(src : String, target : String) : Nil
    {% if flag?(:windows) %}
      if File.exists?(target)
        begin
          File.delete(target)
        rescue File::Error
          File.delete("#{target}.old") if File.exists?("#{target}.old")
          File.rename(target, "#{target}.old")
        end
      end
      FileUtils.cp(src, target)
    {% else %}
      begin
        File.rename(src, target)
      rescue File::Error
        tmp = "#{target}.new"
        FileUtils.cp(src, tmp)
        File.rename(tmp, target)
      end
    {% end %}
  end

  # rpath к каталогу бинарника для libs.ship: ld.so/dyld резолвят реальный
  # путь symlink'а, поэтому `$ORIGIN` = каталог с библиотеками и при
  # запуске через carat/bin; покрывает и link-time, и dlopen по имени.
  private def self.rpath_flag : String
    {% if flag?(:darwin) %}
      "-Wl,-rpath,@loader_path"
    {% else %}
      "-Wl,-rpath,$ORIGIN"
    {% end %}
  end

  # Сборка одного бинарника: компилятор пишет всё (exe, PDB, .obj, DLL от
  # copy_dlls) в закрытый staging в tmp — в каталоге назначения появляются
  # только готовые файлы: exe + libs.ship, с replace-танцем на каждый
  # (прямой -o поверх запущенного бинарника падает с ETXTBSY / LNK1201 на
  # PDB). env — CRYSTAL_CACHE_DIR воркера.
  # version (имя тега установки / identity для HEAD) добавляется в env
  # как SHARD_VERSION — компилятор вшивает её в бинарник через
  # {{ env("SHARD_VERSION") }}.
  private def self.build_one(meta : ShardMeta, bin : ShardMeta::BinarySpec,
                             dir : String, out_dir : String, release : Bool,
                             warn_overwrite : Bool, os : String,
                             dep_flags : Array(String), dep_link_flags : Array(String),
                             version : String?, env : Hash(String, String),
                             shard_bin_dir : String?) : Nil
    puts "Building #{bin.name} (#{meta.name} #{meta.version}, #{release ? "release" : "dev"})..."
    # Свои флаги бинарника + флаги зависимостей, uniq с сохранением порядка
    # (свои первыми — селекторы зависимостей их не перекрывают).
    flags = (select_flag_list(bin.flags, os) + dep_flags).uniq
    link_flags = absolutize_link_flags(uniq_link_flags(select_flag_list(bin.link_flags, os) + dep_link_flags), dir)
    # ship-файлы резолвятся до сборки: от них зависит rpath
    ship = Libs.ship_files(bin, dir, os)
    link_flags << rpath_flag unless ship.empty?
    args = ["build", "--no-color"]
    args << "--release" if release
    args += flags
    args += ["--link-flags", link_flags.join(' ')] unless link_flags.empty?
    staging = File.join(Paths.tmp_dir, "build-#{bin.name}-#{Random::Secure.hex(4)}")
    Dir.mkdir_p(staging)
    staged = File.join(staging, Carat.bin_artifact_name(bin.name))
    args += ["-o", staged, bin.main]
    begin
      env = env.dup
      env["SHARD_VERSION"] = version if version
      unless BuildPool.spawn_process("crystal", args, dir, env)
        raise Error.new("build failed: #{bin.name}")
      end
      unless Artifact.binary?(staged)
        raise Error.new("#{staged}: artifact is not a native executable (magic bytes check failed)")
      end
      # ship-файлы — через копию в staging: replace_file на Unix делает
      # rename, и файл уехал бы из сторa исходников (второй бинарник шарда
      # его уже не найдёт)
      staged_ship = ship.map do |c|
        dst = File.join(staging, File.basename(c))
        FileUtils.cp(c, dst)
        dst
      end
      companions = staged_ship + Libs.auto_dlls(staging, ship)
      isolated = !companions.empty?
      dest = isolated && shard_bin_dir ? shard_bin_dir : out_dir
      target = File.join(dest, Carat.bin_artifact_name(bin.name))
      overwritten = File.exists?(target)
      Libs.place(staged, companions, bin, out_dir, shard_bin_dir, warn_overwrite, isolated: isolated)
      if overwritten
        logger.log("overwrite #{target}: #{meta.name} #{meta.version} replaced previous binary")
      end
    ensure
      FileUtils.rm_rf(staging)
    end
  end
end
