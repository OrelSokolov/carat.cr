# carat bump: версия в shard.yml и релизный тег рождаются одной командой —
# тем же инструментом, что потом ставит шард по этой паре (latest_tag читает
# теги, clone_git — version из shard.yml), поэтому они не могут разъехаться.
# Тег — v<version> (релизные workflow срабатывают на `tags: ["v*"]`),
# version в shard.yml — без префикса.
# Коммит и тег локальные; push — только по явному --push (как `npm version`,
# без `git push --follow-tags`).

module Carat
  class Bump
    # Префикс релизного тега: version 1.2.3 → тег v1.2.3.
    TAG_PREFIX = "v"
    # Версия с major выше этого порога — календарная (YYYY.MM.DD[.N]). Схема
    # следующей версии наследуется от текущей: semver-шаги patch|minor|major
    # — только от semver, bump без аргумента (календарный) — только от
    # календарной; сменить схему можно лишь явной версией (`carat bump
    # <version>`), чтобы 0.1.0 не превращался в 2026.12.29 молча.
    CALVER_MAJOR = 2000

    # Верхнеуровневая `version:` (column 0 — `version:` зависимостей с
    # отступом не матчится): группа 2 — значение, с кавычками или без; идёт
    # до пробела/#, так что trailing-комментарий остаётся на месте. `/m`
    # обязателен: в Crystal (в отличие от Ruby) `^` без него — только начало
    # строки-строки, а не начало любой линии.
    VERSION_LINE = /^(version:[ \t]*)("[^"\r\n]*"|'[^'\r\n]*'|[^ \t#\r\n]+)/m

    # rest — аргумент после флагов: nil | patch|minor|major | явная версия.
    # dir — каталог шарда (по умолчанию текущий).
    def initialize(@dir : String = Dir.current, @dry_run : Bool = false,
                   @commit : Bool = true, @tag : Bool = true, @push : Bool = false)
    end

    def run(arg : String? = nil) : Nil
      raise Error.new("--push cannot be combined with --no-commit") if @push && !@commit
      # Тег без своего коммита указывал бы на состояние со старой version в
      # shard.yml — поэтому --no-commit подразумевает --no-tag.
      tag = @tag && @commit
      shard_yml = File.join(@dir, "shard.yml")
      raise Error.new("carat bump runs in a shard directory: no shard.yml in #{@dir}") unless File.exists?(shard_yml)
      unless Carat.git(["rev-parse", "--is-inside-work-tree"], @dir).try(&.strip) == "true"
        raise Error.new("carat bump needs a git repository (commit + tag): #{@dir} is not one")
      end
      # Не коммитим чужое: bump делает свой коммит, изменённые файлы должны
      # быть закоммичены или спрятаны (untracked не мешают — не входят в commit).
      dirty = Carat.git(["status", "--porcelain", "--untracked-files=no"], @dir).to_s.strip
      raise Error.new("uncommitted changes in #{@dir}: commit or stash them first — bump makes its own commit") unless dirty.empty?

      meta = ShardMeta.from_file(shard_yml)
      new = Bump.next_version(meta.version, arg, existing_tags(remote: arg.nil?), Time.local)
      tag_name = Bump.tag_name(new)
      puts "#{meta.name} #{meta.version} -> #{new}"
      if @dry_run
        steps = ["version: #{new} in shard.yml"]
        steps << "commit \"Bump version to #{new}\"" if @commit
        steps << "tag #{tag_name}" if tag
        steps << "push branch + tag to origin" if @push
        puts "dry-run: " + steps.join(", ")
        return
      end

      File.write(shard_yml, Bump.rewrite(File.read(shard_yml), new))
      return unless @commit
      run_git(["add", "shard.yml"])
      run_git(["commit", "-m", "Bump version to #{new}"])
      run_git(["tag", tag_name]) if tag
      return unless @push
      run_git(["push", "origin", "HEAD"])
      run_git(["push", "origin", tag_name]) if tag
    end

    # Все теги, которые могут занять следующее имя: локальные, а для
    # календарного bump'а — ещё и remote (origin), иначе два человека в один
    # день независимо получат один и тот же YYYY.MM.DD.N. Сеть/приватность
    # не блокируют: ls-remote уже печатает причину в stderr, при неудаче
    # считаем только локальные. URL берём через `config --get` (а не
    # `remote get-url`): для репо без remote он молчит, а не печатает error.
    private def existing_tags(remote : Bool) : Array(String)
      tags = Carat.git(["tag", "-l"], @dir).to_s.split('\n')
      if remote && (url = Carat.git(["config", "--get", "remote.origin.url"], @dir).try(&.strip)) && !url.empty?
        tags += Carat.remote_tags(url).keys
      end
      tags
    end

    private def run_git(args : Array(String)) : Nil
      unless Carat.shell.run("git", args, @dir)
        raise Error.new("git #{args.join(' ')} failed in #{@dir}")
      end
    end

    # Календарная ли версия: major > CALVER_MAJOR (2026.12.29, 2026.12.29.1).
    def self.calver?(version : String) : Bool
      SemVer.parse(version).major > CALVER_MAJOR
    end

    # Следующая версия по аргументу командной строки:
    #   nil               → YYYY.MM.DD (первый bump за день) / YYYY.MM.DD.N
    #                       (N+1 по существующим тегам дня; авто-теги вида
    #                       YYYY.MM.DD-<secs> не считаются); для не-календарной
    #                       текущей версии отказ — иначе схема сменится молча;
    #   patch|minor|major → semver-шаг от текущей; для календарной версии
    #                       отказ — шаг не имеет смысла;
    #   иное              → явная версия (v-префикс допустим) — единственный
    #                       способ сменить схему.
    # Результат не равен текущей и не занят тегом. Префикс тега не важен:
    # v1.2.3 и 1.2.3 (теги до префикса) занимают одну и ту же версию.
    def self.next_version(current : String, arg : String?, tags : Array(String), today : Time = Time.local) : String
      tags = tags.map(&.lchop(TAG_PREFIX))
      if arg.nil?
        unless calver?(current)
          raise Error.new("#{current} is not a calendar version (major <= #{CALVER_MAJOR}): `carat bump` without an argument yields YYYY.MM.DD[.N] and would switch the scheme — use `carat bump patch|minor|major` or `carat bump <version>`")
        end
        day = today.to_s("%Y.%m.%d")
        max_n = 0
        taken = false
        tags.each do |tag|
          if tag == day
            taken = true
          elsif m = tag.match(/\A#{Regex.escape(day)}\.(\d+)\z/)
            taken = true
            max_n = Math.max(max_n, m[1].to_i)
          end
        end
        return taken ? "#{day}.#{max_n + 1}" : day
      end

      version = if {"patch", "minor", "major"}.includes?(arg)
                  if calver?(current)
                    raise Error.new("#{current} looks like a calendar version (major > #{CALVER_MAJOR}): #{arg} does not apply — use `carat bump` (YYYY.MM.DD[.N]) or `carat bump <version>`")
                  end
                  bump_semver(current, arg)
                else
                  unless SemVer.parsable?(arg)
                    raise Error.new("not a version: #{arg} (expected patch|minor|major|<X.Y.Z>)")
                  end
                  arg.lchop('v')
                end
      raise Error.new("shard.yml is already at #{current}") if version == current
      raise Error.new("tag #{tag_name(version)} already exists") if tags.includes?(version)
      version
    end

    # Имя релизного тега для версии: 1.2.3 → v1.2.3.
    def self.tag_name(version : String) : String
      TAG_PREFIX + version
    end

    # semver-шаг: pre-release текущей отбрасывается (1.2.3-beta + patch →
    # 1.2.4), дальше стандартно: patch → X.Y.(Z+1), minor → X.(Y+1).0,
    # major → (X+1).0.0.
    def self.bump_semver(current : String, step : String) : String
      v = SemVer.parse(current)
      case step
      when "patch" then "#{v.major}.#{v.minor}.#{v.patch + 1}"
      when "minor" then "#{v.major}.#{v.minor + 1}.0"
      else              "#{v.major + 1}.0.0"
      end
    end

    # Меняет только значение верхнеуровневой `version:` — построчно, не через
    # YAML.dump (он снёс бы комментарии и порядок ключей shard.yml). Остальное
    # содержимое, включая CRLF и trailing-комментарий, сохраняется.
    def self.rewrite(content : String, version : String) : String
      m = VERSION_LINE.match(content) || raise Error.new("no top-level `version:` line in shard.yml")
      content[0...m.begin(2)] + version + content[m.end(2)..]
    end
  end
end
