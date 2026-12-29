# Глобальная установка: staging (клон по тегу/HEAD или локальная копия),
# identity (version / version+git.commit.<sha>), стор версий с current-
# указателем, сборка + apps, update по semver/коммиту.

module Carat
  # ------------------------------------------------------------------
  # Ядро: теги и клонирование git-источника (GlobalInstaller и Deploy)
  # ------------------------------------------------------------------

  # Все semver-теги репозитория: {имя тега => коммит}. Аннотированные теги
  # идут двумя строками: ^{} (peeled) указывает на сам коммит и перебивает
  # указатель тег-объекта. Нет подходящих тегов — пустой хэш.
  def self.remote_tags(url : String) : Hash(String, String)
    refs = Carat.git(["ls-remote", "--tags", url]) || return {} of String => String
    tags = {} of String => String
    refs.each_line do |line|
      next unless match = line.match(/\A([0-9a-f]{40})\trefs\/tags\/([^^\s]+)(\^\{\})?\z/)
      sha, name, peeled = match[1], match[2], match[3]?
      next unless SemVer.parsable?(name)
      if peeled || !tags.has_key?(name)
        tags[name] = sha
      end
    end
    tags
  end

  # Старший semver-тег репозитория (резолв как у shards: git-зависимость
  # без версии — это последний релизный тег, а не HEAD ветки). Нет подходящих
  # тегов — nil, caller клонирует HEAD дефолтной ветки.
  def self.latest_tag(url : String) : String?
    remote_tags(url).max_by? { |name, _| SemVer.parse(name) }.try(&.[0])
  end

  # Клон git-источника в tmp-staging по релизному тегу (nil — HEAD дефолтной
  # ветки): shallow-clone --depth 1. Возвращает {meta, staged, identity}:
  # identity — version из shard.yml для тега (стабильно, как в shard.lock)
  # или version+git.commit.<sha> для HEAD. Используют GlobalInstaller.stage
  # и `carat deploy <src>`.
  def self.clone_git(source : Source, tag : String?) : {ShardMeta, String, String}
    hint = source.name || "shard"
    staged = File.join(Paths.tmp_dir, "#{hint}-#{Random::Secure.hex(4)}")
    puts "Cloning #{source.location} (#{tag || "default branch HEAD"})..."
    clone_args = ["-c", "advice.detachedHead=false", "clone", "--quiet", "--depth", "1"]
    clone_args.concat(["--branch", tag]) if tag
    clone_args << source.location << staged
    unless Carat.shell.run("git", clone_args, nil)
      FileUtils.rm_rf(staged) if Dir.exists?(staged)
      # git уже напечатал свою причину выше (вывод наследуется); сюда —
      # подсказка про самый частый случай приватного репозитория.
      # Авторизация делегирована git'у: ssh-ключи, credential helper
      # или https-токен работают как в любом другом git clone.
      raise Error.new("git clone failed: #{source.location}" \
                      " — for a private repository make sure git can authenticate" \
                      " (ssh key loaded, credential helper or https token)")
    end
    meta = ShardMeta.from_file(File.join(staged, "shard.yml"))
    if tag
      {meta, staged, meta.version}
    else
      sha = Carat.git(["rev-parse", "HEAD"], staged).try(&.strip) ||
            raise Error.new("git rev-parse failed in #{staged}")
      {meta, staged, "#{meta.version}+git.commit.#{sha[0, 10]}"}
    end
  end

  # ------------------------------------------------------------------
  # Глобальная установка
  # ------------------------------------------------------------------

  class GlobalInstaller
    # release=false — dev-сборка (без --release);
    # only_shards=true — только клонирование и `shards install`, без сборки
    # бинарников (`carat only install`);
    # head=true — всегда HEAD дефолтной ветки (`carat install head <src>`),
    # игнорируя релизные теги — свежий master, пускай экспериментальный;
    # version — точная версия (`carat install <src> --version 1.1.0`, как
    # `gem install foo --version`): ставится тег с этой версией вместо
    # старшего semver-тега;
    # force_build=true (`--build`) — не пробовать прекомпилированные
    # ассеты релиза, сразу собирать из исходников.
    def initialize(@src : String, @with_examples : Bool = false, @system : Bool = false,
                   @release : Bool = true, @only_shards : Bool = false, @head : Bool = false,
                   @version : String? = nil, @force_build : Bool = false)
    end

    def install : Nil
      source = Carat.resolve_source(@src)
      Paths.ensure_global_dirs
      bin_dir = target_bin_dir
      meta, staged, identity, tag = stage(source)
      previous = installed_version(meta.name)
      store = promote(meta, staged, identity)
      prepare_runtime(meta, bin_dir)
      Carat.install_dependencies(meta, store)
      build_all(meta, store, bin_dir, source, tag, identity)
      File.write(Paths.current_pointer(meta.name), identity)
      Carat.logger.log("install #{meta.name} #{identity} from #{source.location} to #{bin_dir} (previous: #{previous || "none"})")
      after_system_install(bin_dir)
      if @only_shards
        puts "Installed shards of #{meta.name} #{identity} -> #{store}"
      else
        puts "Installed #{meta.name} #{identity} -> #{bin_dir}"
      end
    end

    def update : Nil
      source = Carat.resolve_source(@src)
      Paths.ensure_global_dirs
      bin_dir = target_bin_dir
      meta, staged, identity, tag = stage(source)
      installed = installed_version(meta.name)
      unless installed
        FileUtils.rm_rf(staged)
        raise Error.new("#{meta.name} is not installed globally; run: carat install #{@src}")
      end
      # Identity совпала — стоит ровно тот же тег/коммит, выходим. Дальше
      # semver по базовой версии (build-метаданные +git.commit.<sha> в
      # сравнении не участвуют): старший тег обновляет, младший — не
      # даунгрейдит. Равная версия с другим identity — master уехал без
      # bump'а version: обновляемся по изменившемуся коммиту.
      if identity == installed
        FileUtils.rm_rf(staged)
        puts "#{meta.name} #{installed} is up to date"
        return
      end
      cmp = SemVer.parse(meta.version) <=> SemVer.parse(installed)
      if cmp < 0
        FileUtils.rm_rf(staged)
        puts "Remote #{meta.name} #{identity} is older than installed #{installed}; nothing to do"
        return
      end
      puts "Updating #{meta.name} #{installed} -> #{identity}"
      store = promote(meta, staged, identity)
      prepare_runtime(meta, bin_dir)
      Carat.install_dependencies(meta, store)
      build_all(meta, store, bin_dir, source, tag, identity)
      File.write(Paths.current_pointer(meta.name), identity)
      Carat.logger.log("update #{meta.name} #{installed} -> #{identity} from #{source.location}")
      after_system_install(bin_dir)
      if @only_shards
        puts "Updated shards of #{meta.name} #{identity} -> #{store}"
      else
        puts "Updated #{meta.name} #{identity} -> #{bin_dir}"
      end
    end

    # До зависимостей и сборки (fail fast, как check_writable_dir):
    # системные библиотеки из libs.system должны грузиться, запущенные
    # бинарники шарда — быть закрыты (только Windows; на Unix замена
    # атомарным rename безопасна). Молчаливый kill недопустим: редактор
    # с несохранёнными буферами.
    private def prepare_runtime(meta : ShardMeta, bin_dir : String) : Nil
      Libs.check_system(meta)
      Processes.guard(meta, bin_dir, shard_bin_dir(meta))
    end

    # Каталог шарда для бинарников с libs.ship; nil в only-режиме не нужен.
    private def shard_bin_dir(meta : ShardMeta) : String
      @system ? Paths.system_shard_bin_dir(meta.name) : Paths.shard_bin_dir(meta.name)
    end

    # Сборка бинарников (и примеров); в режиме only — пропускается, ставятся
    # только зависимости. Сначала — попытка прекомпилированных ассетов
    # релиза (Prebuilt): теговая установка, GitHub-источник, не dev и не
    # --build; любая неудача внутри — тихий откат на сборку из исходников.
    # В сборку прокидывается версия (SHARD_VERSION, см. Build.build_binaries):
    # имя релизного тега для теговой установки (как CI вшивает в релизы),
    # identity (version+git.commit.<sha>) для HEAD.
    private def build_all(meta : ShardMeta, store : String, bin_dir : String,
                          source : Source, tag : String?, identity : String) : Nil
      return if @only_shards
      build_version = tag || identity
      lib_dir = shard_bin_dir(meta)
      prebuilt = false
      if @release && !@force_build && tag &&
         (gh = Prebuilt.github_repo(source.location)) &&
         Prebuilt.install(meta, gh[0], gh[1], tag, bin_dir, lib_dir)
        prebuilt = true
      end
      unless prebuilt
        Carat.build_binaries(meta, store, bin_dir, @release, version: build_version,
          shard_bin_dir: lib_dir)
      end
      build_examples(meta, store, build_version, lib_dir)
      Libs.finalize(meta, lib_dir, machine: @system)
      # GUI-приложения (`launchers:`) получают иконку + нативный лаунчер.
      Apps.install(meta, store, bin_dir, lib_dir)
    end

    # Каталог назначения: --system кладёт бинарники системно; стор версий и
    # current-указатель в любом случае остаются в ~/.carat/shards.
    private def target_bin_dir : String
      dir = @system ? Paths.system_bin_dir : Paths.bin_dir
      Carat.check_writable_dir(dir) if @system
      dir
    end

    # Windows + --system: каталог установки нужно добавить в системный
    # (Machine) PATH — как rake install, но на уровне машины. Идемпотентно;
    # неудача не фатальна (бинарники уже установлены).
    {% if flag?(:windows) %}
      private def after_system_install(bin_dir : String) : Nil
        Libs.register_path(bin_dir, machine: true) if @system
      end
    {% else %}
      private def after_system_install(bin_dir : String) : Nil
      end
    {% end %}

    # --with-examples: build the optional examples: section too, into
    # ~/.carat/examples (separate from the PATH-facing bin dir).
    private def build_examples(meta : ShardMeta, store : String, version : String,
                               shard_bin_dir : String) : Nil
      return unless @with_examples
      if meta.examples.empty?
        puts "#{meta.name}: no examples: entry in shard.yml, skipping examples"
        return
      end
      built = Carat.build_examples(meta, store, Paths.examples_dir, version: version,
        shard_bin_dir: shard_bin_dir)
      Carat.logger.log("examples #{meta.name} #{meta.version} -> #{Paths.examples_dir} (#{built.map { |p| File.basename(p) }.join(", ")})")
      puts "Examples -> #{Paths.examples_dir}"
    end

    # Клонирование в staging-каталог. Возвращает {meta, staged, identity,
    # tag}: identity — то, что устанавливаем и пишем в current-указатель.
    # Для релизного тега это version из shard.yml (стабильно, как в
    # shard.lock); для HEAD — version+git.commit.<sha> (нотация shard.lock
    # для веточных зависимостей): разный коммит master'а = разный identity,
    # и update видит движение ветки даже без bump'а version. tag — релизный
    # тег, по которому клонировались (nil для HEAD/локального каталога):
    # по нему Prebuilt ищет ассеты релиза. По умолчанию резолв как у
    # shards: старший semver-тег, HEAD дефолтной ветки — только если тегов
    # нет; head-режим всегда берёт HEAD.
    private def stage(source : Source) : {ShardMeta, String, String, String?}
      # --version: точный тег вместо старшего; конфликтует с head и имеет
      # смысл только для git-источников (локальный каталог не версионирован).
      if @version
        raise Error.new("--version cannot be combined with head") if @head
        if source.kind.local?
          raise Error.new("--version is only valid for git sources: #{source.location} is a local directory")
        end
      end
      case source.kind
      in Source::Kind::Local
        meta = ShardMeta.from_file(File.join(source.location, "shard.yml"))
        staged = File.join(Paths.tmp_dir, "#{meta.name}-#{Random::Secure.hex(4)}")
        Carat.copy_tree(source.location, staged)
        {meta, staged, meta.version, nil}
      in Source::Kind::Git
        tag = if @head
                nil
              elsif v = @version
                resolve_tag(source.location, v)
              else
                Carat.latest_tag(source.location)
              end
        meta, staged, identity = Carat.clone_git(source, tag)
        {meta, staged, identity, tag}
      end
    end

    # Тег с точной версией для `--version` (как `gem install --version`):
    # имя тега нормализуется через SemVer (v-префикс, build-метаданные), то
    # есть `--version 1.1.0` находит и тег v1.1.0. Нет такого тега — ошибка
    # со списком доступных версий.
    private def resolve_tag(url : String, version : String) : String
      unless SemVer.parsable?(version)
        raise Error.new("invalid --version: #{version} (expected e.g. 1.1.0)")
      end
      wanted = SemVer.parse(version)
      tags = Carat.remote_tags(url)
      match = tags.keys.find { |name| SemVer.parse(name) == wanted }
      return match if match
      available = tags.keys.sort_by { |name| SemVer.parse(name) }.reverse.join(", ")
      raise Error.new("#{url}: no release tag for version #{version}" \
                      "#{available.empty? ? " (the repo has no release tags)" : " (available: #{available})"}")
    end

    # Перенос staging-каталога в стор версий ~/.carat/shards/<name>/<identity>/
    private def promote(meta : ShardMeta, staged : String, identity : String) : String
      store = Paths.shard_dir(meta.name, identity)
      FileUtils.rm_rf(store) if Dir.exists?(store)
      Dir.mkdir_p(File.dirname(store))
      File.rename(staged, store)
      store
    end

    private def installed_version(name : String) : String?
      pointer = Paths.current_pointer(name)
      File.exists?(pointer) ? File.read(pointer).strip : nil
    end
  end
end
