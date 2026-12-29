# CLI: разбор аргументов (install/update/user/system/dev/only/shards/
# exec/completion/self), USAGE, автокомплит (bash complete -C, fish
# __complete), carat exec (PATH c ./.carat/bin).

module Carat
  # ------------------------------------------------------------------
  # exec (аналог bundle exec)
  # ------------------------------------------------------------------

  def self.exec_command(command : String, args : Array(String)) : Nil
    bin = Paths.project_bin
    unless Dir.exists?(bin)
      raise Error.new("#{bin} not found; run `carat install` in the project first")
    end
    env_hash = ENV.to_h
    current = env_hash["PATH"]? || ""
    new_path = "#{bin}#{env.path_separator}#{current}"
    # Process.exec с env не ищет команду по PATH — резолвим сами
    resolved = executable_file?(File.join(bin, command)) ? File.join(bin, command) : shell.which(command)
    raise Error.new("command not found: #{command}") unless resolved
    env_hash["PATH"] = new_path
    Process.exec(resolved, args, env: env_hash)
  end

  # ------------------------------------------------------------------
  # CLI
  # ------------------------------------------------------------------

  USAGE = <<-TEXT
    carat #{VERSION} — global binary installer for Crystal shards

    Usage:
      carat install <src>   Global install: clone -> build -> binaries in ~/.carat/bin
                            Resolves like shards: the latest release tag when
                            the repo has tags, otherwise the default branch HEAD
                            <src>: owner/repo | name | git URL (https://, ssh://,
                            git@host:path) | local directory
                            Private repos work too: auth is delegated to git
                            (ssh keys, credential helper, https token)
      carat install head <src>
                            Always the default branch HEAD (fresh master,
                            experimental): the install is pinned per commit
                            (version+git.commit.<sha>), so `carat update head`
                            follows every push, tagged or not
      carat install .       Global install of the shard in the current directory
                            (local shard development)
      carat install         In a project with shard.yml: shards install + build
                            binaries into ./.carat/bin
      carat update <src>    Update globally installed shard if remote identity
                            is newer (tag: semver decides; head: any new commit)
      carat update head <src>
                            Re-resolve the default branch HEAD and rebuild
      carat update          In a project: delegates to shards update + rebuild
                            binaries into ./.carat/bin
      carat user remove <name>
                            Remove a globally installed (user scope) shard:
                            binaries from ~/.carat/bin, examples, GUI apps
                            with their launchers, the source store and the
                            version pointer
      carat system remove <name>
                            Same for a --system install: removes binaries from
                            the system dir (/usr/local/bin,
                            %ProgramFiles%\\carat\\bin on Windows); examples,
                            apps and the store are cleaned the same way.
                            Needs root/Administrator — fails fast if not
      carat dev install     Like install, but builds without --release
                            (plain crystal build: faster codegen, for iteration)
      carat dev update      Same for update
      carat only install    Like install, but only installs shards (shards install),
                            no binary build
      carat only update     Same for update (shards update only)
                            (`shards` is a synonym of `only`: carat shards install)
      carat exec <cmd> ...  Run <cmd> with ./.carat/bin prepended to PATH
      carat bump [patch|minor|major|<version>] [--dry-run] [--no-commit] [--no-tag] [--push]
                            In a shard directory: set version in ./shard.yml,
                            commit "Bump version to X" and tag vX — the pair
                            carat later installs by, from one tool. No argument:
                            calendar version YYYY.MM.DD (first bump of the day)
                            or YYYY.MM.DD.N (next; N over local and remote
                            tags) — refused unless the current version is
                            calendar too (major > 2000), so the scheme is
                            never switched silently. patch|minor|major: semver
                            step from the current version — refused for
                            calendar versions. <version>: explicit (the only
                            way to switch the scheme). --dry-run prints the
                            plan; --no-commit keeps the edit uncommitted
                            (implies --no-tag); --push also pushes the branch
                            and the tag to origin (nothing is pushed
                            otherwise)
      carat deploy [src] [target]
                            Build and deploy a daemon shard to a Linux
                            server over ssh, capistrano-style: versioned
                            releases + current symlink + systemd units
                            (needs `daemon:` in binaries:). <src>: local
                            directory, owner/repo or git URL — resolved
                            like install (latest release tag, else branch
                            HEAD; shallow-cloned, clone disposed after);
                            default — the shard in the current directory.
                            Target: user@host[:port] or a server name from
                            deploy.yml (of the deployed shard); without a
                            target — the single server defined there.
                            Needs root or passwordless sudo on the server —
                            fails fast, before the local build
      carat deploy rollback [target]
                            Point `current` at the previous release and
                            restart the services
      carat logs [target]   Last 200 journalctl lines of each deployed
                            service (journalctl -u <name>)
      carat status [target] systemctl status of the deployed services +
                            the current release
      carat completion install
                            Shell autocompletion (bash/fish; zsh hint)
      carat self install   Install-or-update carat itself from the canonical
                            repository (OrelSokolov/carat.cr)
      carat self update    The same thing (alias of carat self install)

    Options:
      --with-examples      Also build the optional examples: section
                            (global: ~/.carat/examples, project: ./.carat/examples)
      --system             Install binaries into the system dir instead of
                            ~/.carat/bin (Unix: /usr/local/bin, Windows:
                            %ProgramFiles%\\carat\\bin + system PATH).
                            Needs root/Administrator — fails fast with a
                            clear error if not.
      --version <ver>      Install a specific version (git release tag), like
                            `gem install gem --version`: carat install
                            owner/repo --version 1.1.0. Without it the latest
                            release tag is resolved (shards behavior)
      --build              Skip prebuilt release binaries: always compile from
                            source, even when the release ships matching
                            prebuilt assets

    Prebuilt binaries:
      On a tagged GitHub install carat first looks for prebuilt release
      assets matching your platform (linux/macos/windows, x86_64/arm64) —
      no local toolchain needed. Canonical name:
        {name}-{version}-{os}-{arch}.tar.gz (or .zip)
      Common synonyms are matched too (darwin/macos, amd64/x86_64,
      aarch64/arm64, v-prefixed or missing version, any token order).
      If nothing matches (or anything fails), carat silently falls back
      to compiling from source — prebuilt never breaks an install.
      GITHUB_TOKEN / GH_TOKEN in the environment is used for private
      repos and rate limits. `--build` forces source compilation.

    Build environment:
      `crystal build` runs with SHARD_VERSION in the environment — the
      version carat resolved: the release tag name for a tagged install
      (like CI injects into release builds), version+git.commit.<sha> for
      a HEAD install. A shard can embed its version at compile time:
        VERSION = {{ env("SHARD_VERSION") || "dev" }}

    Directories:
      ~/.carat/bin/                  global binaries (only entry points)
      ~/.carat/examples/             global example binaries (--with-examples)
      ~/.carat/apps/<name>/          GUI apps (app: binaries + icons)
      ~/.carat/shards/<name>/bin/    binaries with libs.ship: exe + libraries
                                     together (symlink in ~/.carat/bin on Unix,
                                     the dir on PATH on Windows)
      ~/.carat/shards/<name>/<identity>/  global source store, per installed version
                            (tag: 1.2.3; HEAD: 1.2.3+git.commit.a1b2c3d4e5)
      ~/.carat/shards/<name>/current installed identity pointer (see above)
      ~/.carat/logs/carat.log        install/overwrite/update audit log
      ./.carat/bin/                  project binaries
      ./.carat/examples/             project example binaries (--with-examples)

    Dynamic libraries (`libs:` in binaries:):
      system:  libraries that must already exist on the host — checked
               before anything is built; missing → carat refuses to install
      ship:    files copied NEXT TO the binary. Entries: a path in the shard
               (ext/foo.dll, missing = install error), a bare name (sqlite3.dll)
               = requirement verified after the build — copy_dlls or the release
               archive must provide it, or a glob (optional). The binary moves
               to ~/.carat/shards/<name>/bin/ with them (Windows: the exe
               directory is the first DLL search path; Unix: an rpath to the
               executable's directory is added). Example:
                 libs:
                   system: { linux: [libsqlite3.so.0], darwin: [libsqlite3.dylib] }
                   ship:   { windows: [ext/foo.dll, sqlite3.dll, ext/*opt*] }

    Desktop apps (GUI):
      A binary with a `launchers:` mapping in shard.yml gets desktop
      integration beyond the PATH entry:
        launchers:
          terminal: true    # default, always: binary in ~/.carat/bin
          menu: true        # application menu (.desktop / Start Menu /
                            # ~/Applications .app bundle on macOS)
          desktop: true     # shortcut on the desktop, in addition to menu
      The icon comes from `assets:appicon:` (PNG or SVG, checked by magic
      bytes); no conversion pipeline is needed — .ico/.icns wrap the PNG
      as a container. The app itself knows nothing about carat: its assets
      live next to the binary (portable-app convention).

    Deploy (daemons on a Linux server):
      A binary with a `daemon:` mapping is a system service — `carat
      deploy user@ip` ships it to a server in one command: local build,
      scp, capistrano-style versioned releases (releases/<identity>/ +
      current symlink) and a systemd unit pointing at current/<name>.
      The server needs only ssh and systemd. The src may be the current
      directory (default), a local directory or a git source
      (owner/repo | git URL) resolved like install — no checkout needed:
        carat deploy OrelSokolov/echo-server.cr user@ip
      Servers can be named in deploy.yml next to shard.yml:
        servers:
          production:
            host: 203.0.113.10
            user: deploy        # default root
            port: 22            # default 22
            path: /opt/myapp    # default /opt/<shard-name>
      user@host is not a secret (auth is ssh keys, like a git remote) —
      Capistrano commits config/deploy/*.rb the same way. Deploy needs
      root or passwordless sudo (checked before the build); updates are
      an atomic symlink switch + systemctl restart, verified with
      is-active (journal tail on failure). `carat deploy rollback`
      switches to the previous release. No cross-compilation: deploy
      from a Linux host of the server's architecture.
  TEXT

  # Подкоманды для автокомплита; "__complete" скрытая — не показывается.
  COMMANDS = ["install", "update", "user", "system", "dev", "only", "shards", "exec", "bump", "deploy", "logs", "status", "completion", "self"]

  # Канонический репозиторий carat — источник для `carat self ...`.
  CARAT_SOURCE = "OrelSokolov/carat.cr"

  # `--flag value` / `--flag=value`: достаёт значение флага из аргументов и
  # убирает его (и значение) из списка. Флага нет — nil.
  private def self.option_value(rest : Array(String), flag : String) : String?
    if i = rest.index(flag)
      rest.delete_at(i)
      value = rest[i]?
      raise Error.new("#{flag} requires a value (#{flag} 1.1.0)") unless value
      rest.delete_at(i)
      value
    elsif i = rest.index { |a| a.starts_with?("#{flag}=") }
      value = rest[i][(flag.size + 1)..]
      raise Error.new("#{flag} requires a value (#{flag} 1.1.0)") if value.empty?
      rest.delete_at(i)
      value
    end
  end

  # `carat self install` / `carat self update` — install-or-update самого carat
  # из канонического репозитория. Если указатель версии уже есть
  # (~/.carat/shards/carat/current) — путь update, иначе — полная установка.
  # Репозиторий carat не тегируется под каждый релиз — self всегда идёт по
  # HEAD master'а (head-режим): identity version+git.commit.<sha> меняется с
  # каждым пушем, update видит движение и без bump'а version.
  def self.self_command(with_examples : Bool = false, system : Bool = false) : Nil
    installer = GlobalInstaller.new(CARAT_SOURCE, with_examples, system, head: true)
    if File.exists?(Paths.current_pointer("carat"))
      installer.update
    else
      installer.install
    end
  end

  def self.run(argv : Array(String)) : Nil
    # bash `complete -C carat carat` protocol: bash runs us with COMP_LINE/
    # COMP_POINT in the env and argv ["carat", <cur>, <prev>]. Intercepted
    # before normal parsing — a half-typed word must not error. Hidden.
    if ENV.has_key?("COMP_LINE") && argv.size == 3 && argv[0]? == "carat"
      return complete_c
    end
    # The same candidates from words on the command line, for fish and
    # manual use: carat __complete <words...> (last word = one being
    # completed).
    return complete(argv[1..]) if argv[0]? == "__complete"

    # Префикс режима перед install/update: `dev` — сборка без
    # --release, `only`/`shards` — только shards install/update, без сборки
    # бинарников (`shards` — синоним `only` для drop-in `shards install`).
    release = true
    only_shards = false
    if {"dev", "only", "shards"}.includes?(argv[0]?) && {"install", "update"}.includes?(argv[1]?)
      release = false if argv[0] == "dev"
      only_shards = true if {"only", "shards"}.includes?(argv[0])
      argv = argv[1..]
    end

    case command = argv[0]?
    when "install"
      rest = argv[1..]
      with_examples = !rest.delete("--with-examples").nil?
      system = !rest.delete("--system").nil?
      build = !rest.delete("--build").nil?
      head = !rest.delete("head").nil?
      version = option_value(rest, "--version")
      if src = rest[0]?
        GlobalInstaller.new(src, with_examples, system, release, only_shards, head, version, build).install
      else
        raise Error.new("--system is only valid for global installs (carat install <src>)") if system
        raise Error.new("--build is only valid for global installs (carat install <src>)") if build
        ProjectInstaller.new("install", with_examples, release, only_shards).run
      end
    when "update"
      rest = argv[1..]
      with_examples = !rest.delete("--with-examples").nil?
      system = !rest.delete("--system").nil?
      build = !rest.delete("--build").nil?
      head = !rest.delete("head").nil?
      if src = rest[0]?
        GlobalInstaller.new(src, with_examples, system, release, only_shards, head, nil, build).update
      else
        raise Error.new("--system is only valid for global installs (carat update <src>)") if system
        raise Error.new("--build is only valid for global installs (carat update <src>)") if build
        ProjectInstaller.new("update", with_examples, release, only_shards).run
      end
    when "user", "system"
      name = argv[2]?
      unless argv[1]? == "remove" && name
        raise Error.new("usage: carat #{command} remove <shard>")
      end
      Remover.new(name, system: command == "system").remove
    when "exec"
      cmd = argv[1]?
      raise Error.new("usage: carat exec <cmd> [args]") unless cmd
      args = argv.size > 2 ? argv[2..] : [] of String
      exec_command(cmd, args)
    when "bump"
      rest = argv[1..]
      dry_run = !rest.delete("--dry-run").nil?
      commit = rest.delete("--no-commit").nil?
      tag = rest.delete("--no-tag").nil?
      push = !rest.delete("--push").nil?
      if rest.size > 1
        raise Error.new("usage: carat bump [patch|minor|major|<version>] [--dry-run] [--no-commit] [--no-tag] [--push]")
      end
      Bump.new(dry_run: dry_run, commit: commit, tag: tag, push: push).run(rest[0]?)
    when "deploy"
      rest = argv[1..]
      if rest[0]? == "rollback"
        raise Error.new("usage: carat deploy rollback [target]") if rest.size > 2
        Deploy.new(nil, rest[1]?).rollback
      else
        raise Error.new("usage: carat deploy [src] [target]") if rest.size > 2
        src, target = deploy_args(rest)
        Deploy.new(src, target).deploy
      end
    when "logs", "status"
      rest = argv[1..]
      raise Error.new("usage: carat #{command} [target]") if rest.size > 1
      deploy = Deploy.new(nil, rest[0]?)
      command == "logs" ? deploy.logs : deploy.status
    when "completion"
      case argv[1]?
      when "install"
        completion_install
      else
        raise Error.new("usage: carat completion install")
      end
    when "self"
      unless {"install", "update"}.includes?(argv[1]?)
        raise Error.new("usage: carat self install|update")
      end
      rest = argv.size > 2 ? argv[2..] : [] of String
      with_examples = !rest.delete("--with-examples").nil?
      system = !rest.delete("--system").nil?
      self_command(with_examples, system)
    when "--version", "-v", "version"
      puts VERSION
    when "--help", "-h", "help", nil
      puts USAGE
    else
      STDERR.puts "carat: unknown command: #{command}"
      STDERR.puts USAGE
      exit 1
    end
  end

  # ------------------------------------------------------------------
  # Автокомплит (по образцу twinshot): bash дергает сам бинарник через
  # `complete -C carat carat`, fish — через `carat __complete`.
  # ------------------------------------------------------------------

  private def self.complete_c : Nil
    line = ENV["COMP_LINE"]? || ""
    point = ENV["COMP_POINT"]?.try(&.to_i?) || line.size
    before = line[0, Math.min(point, line.size)]
    words = before.split.reject(&.empty?)
    words = words[1..]? || [] of String # drop the "carat" word
    words << "" if before.empty? || before.ends_with?(' ')
    complete(words)
  end

  # Печатает кандидатов по набору слов командной строки: последнее слово
  # дозаполняется, остальное — уже набранное. Фильтруем по префиксу и
  # исключаем точное совпадение (иначе bash `complete -C` дописывает
  # кандидата к уже полностью набранному слову при каждом TAB).
  private def self.complete(words : Array(String)) : Nil
    current = words.last? || ""
    typed = words.size > 1 ? words[0...-1] : [] of String
    begin
      candidates_for(typed).each { |c| puts c if c.starts_with?(current) && c != current }
    rescue IO::Error
      # вывод ушел в закрытый пайп (| head) — это нормальный выход
    end
  end

  private def self.candidates_for(typed : Array(String)) : Array(String)
    case typed.first?
    when nil       then COMMANDS + ["--help", "--version"]
    when "exec"    then typed.size == 1 ? exec_candidates : [] of String
    when "bump"    then typed.size == 1 ? ["patch", "minor", "major", "--dry-run", "--no-commit", "--no-tag", "--push"] : [] of String
    when "install" then typed.size == 1 ? ["head", "--with-examples", "--system", "--version", "--build"] : [] of String
    when "update"  then installed_shards + ["head", "--with-examples", "--system", "--build"]
    when "user", "system"
      case typed[1]?
      when nil      then ["remove"]
      when "remove" then installed_shards
      else               [] of String
      end
    when "dev", "only", "shards"
      case typed[1]?
      when nil       then ["install", "update"]
      when "install" then ["head", "--with-examples", "--system", "--build"]
      when "update"  then installed_shards + ["head", "--with-examples", "--system", "--build"]
      else                [] of String
      end
    when "deploy"
      case typed[1]?
      when nil        then ["rollback"] + deploy_servers
      when "rollback" then deploy_servers
      else                 [] of String
      end
    when "logs", "status" then deploy_servers
    when "completion"     then ["install"]
    when "self"           then ["install", "update"]
    else                       [] of String
    end
  end

  # carat exec <TAB>: только проектные бинарники из ./.carat/bin текущего
  # каталога (сам carat исключён). exec — проектная команда, глобальные
  # бинарники и весь PATH не предлагаются.
  private def self.exec_candidates : Array(String)
    candidates = [] of String
    dir = Paths.project_bin
    if Dir.exists?(dir)
      Dir.children(dir).sort.each do |name|
        next if name == "carat" # carat exec carat — не кандидат
        candidates << name if executable_file?(File.join(dir, name))
      end
    end
    candidates
  end

  # carat update <TAB>: глобально установленные шарды.
  private def self.installed_shards : Array(String)
    dir = Paths.shards_dir
    return [] of String unless Dir.exists?(dir)
    Dir.children(dir).sort.select { |name| File.exists?(Paths.current_pointer(name)) }
  end

  # carat deploy|logs|status <TAB>: именованные серверы из deploy.yml
  # текущего каталога (битый yaml — просто без кандидатов).
  private def self.deploy_servers : Array(String)
    Deploy.servers.keys
  rescue Carat::Error
    [] of String
  end

  # carat deploy [src] [target]: один аргумент — это target (user@host или
  # именованный сервер из ./deploy.yml), если похож на него; иначе — источник
  # (тогда target — единственный сервер из deploy.yml самого источника).
  private def self.deploy_args(rest : Array(String)) : {String?, String?}
    return {nil, nil} if rest.empty?
    if rest.size == 1
      arg = rest[0]
      arg.includes?('@') || deploy_servers.includes?(arg) ? {nil, arg} : {arg, nil}
    else
      {rest[0], rest[1]}
    end
  end

  # `complete -C carat carat` into the XDG bash-completion dir — no rc
  # edits, live on the first TAB in a new shell. fish gets a driver that
  # calls `carat __complete`. zsh: bashcompinit hint (no standard dir).
  private def self.completion_install : Nil
    {% if flag?(:windows) %}
      puts "Shell completion is not supported on Windows yet"
      return
    {% end %}

    xdg = ENV["XDG_DATA_HOME"]?
    data_home = xdg && xdg.starts_with?('/') ? xdg : File.join(env.home, ".local", "share")
    bash_dir = File.join(data_home, "bash-completion", "completions")
    Dir.mkdir_p(bash_dir)
    bash_file = File.join(bash_dir, "carat")
    File.write(bash_file, "complete -C carat carat\n")
    puts "Wrote #{bash_file}"

    if shell.which("fish")
      fish_dir = File.join(env.home, ".config", "fish", "completions")
      Dir.mkdir_p(fish_dir)
      File.write(File.join(fish_dir, "carat.fish"),
        %(complete -c carat -f -a '(carat __complete (commandline -opc)[2..-1] "")'\n))
      puts "Wrote #{File.join(fish_dir, "carat.fish")}"
    end

    if shell.which("zsh") || File.exists?(File.join(env.home, ".zshrc"))
      puts "zsh: add to ~/.zshrc:\n  autoload -U +X bashcompinit && bashcompinit\n  complete -C carat carat"
    end
    puts "Completion is live in a new shell (loaded on your first TAB)."
  end
end
