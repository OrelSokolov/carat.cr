<p align="center">
  <img src="logo.png" width="180" alt="carat logo — a faceted diamond" />
  <br>
  <a href="https://github.com/OrelSokolov/carat.cr/actions/workflows/ci.yml">
    <img src="https://github.com/OrelSokolov/carat.cr/actions/workflows/ci.yml/badge.svg"
         alt="CI: crystal build on Linux / macOS / Windows + format check" />
  </a>
  <a href="https://github.com/OrelSokolov/carat.cr/actions/workflows/release.yml">
    <img src="https://github.com/OrelSokolov/carat.cr/actions/workflows/release.yml/badge.svg"
         alt="Release: prebuilt Linux / macOS / Windows binaries" />
  </a>
</p>

# Carat - Painless software distribution for Crystal shards

> What you get:
> 
> - Painless install of any console application as usual package manager
> - Automatic install of any GUI application with SystemMenu\Desktop launcher 
> - Direct daemon deploy from git to your server `carat deploy author/repo user@11.11.11.11`
>
> What you pay:
>
> - nothing, it does not conflict with your standard shards.yml file, it extends it


Extends `shard.yml` with a `binaries:` section — **fully compatible with
standard Crystal installs**: `shards install` / `shards build` / shard.lock
keep working untouched (shards simply ignores the extra key).

- **Build and share your Crystal shards like Ruby gems** — a package can be
  a tool you *use right now*, not just a library you require.
- **Prebuilt binaries out of the box** — when a release ships them,
  `carat install` downloads the binary for your platform instead of
  compiling: no local toolchain needed (see
  [Prebuilt binaries](#prebuilt-binaries-release-assets)).
- **System-wide install as a system binary** — `carat install owner/repo`
  puts a ready-to-run release binary into `~/.carat/bin` (on your PATH).
  One command, immediately useful. No manual installs, no PATH pain.
- **Compile flags per target system** — Windows, Linux and Darwin often
  need different (link) flags; `binaries:` in shard.yml declares them
  per OS, so the same shard builds everywhere.
- **Real-world builds** — custom `main:` files, native `prebuild:` steps
  (rake/cmake/make), explicit archives and link flags: GUI and app shards
  install as easily as hello-world CLIs.
- **Project mode too** — `carat install` in a project delegates to
  `shards install` and builds binaries into `./.carat/bin`;
  `carat exec` runs them like `bundle exec`.
- **Desktop apps** — give a binary `launchers: {menu: true, desktop: true}`
  and add `assets:appicon:` (PNG/SVG), and carat ships it as a real GUI
  app: application-menu entry and/or desktop shortcut per platform
  (XDG `.desktop` / Start Menu `.lnk` / macOS `.app`), icon wrapped for
  the platform — no conversion pipeline (see
  [Desktop apps](#desktop-apps-launchers-and-assetsappicon)).
- **Deploy daemons to a server** — give a binary a `daemon:` mapping and
  run `carat deploy user@ip`: local build, scp, capistrano-style versioned
  releases (`releases/` + `current` symlink) and a systemd unit, activated
  with an atomic switch + `systemctl restart` — one command, the server
  needs only ssh and systemd (see
  [Deploy: daemons on a server](#deploy-daemons-on-a-server)).
- **Self-hosting** — carat installs and updates itself through carat.
- **Shell autocompletion out of the box** — bash, fish and zsh: `carat exec
  <TAB>` completes your project binaries (see
  [Shell autocompletion](#shell-autocompletion)).

In Ruby, a package can be a tool: `gem install` gives you a working binary
in one command, immediately useful. Crystal shards never had that — a CLI
shard meant `git clone`, `crystal build`, and hand-editing your PATH.
carat fixes it:

```
$ carat install OrelSokolov/hello_binary
$ hello_binary
hello_binary 1.1.0: Hello from a carat-installed shard!
```

One command: the shard is fetched from GitHub, its `binaries:` are built
with `crystal build --release`, and self-contained binaries land in
`~/.carat/bin` — on your PATH, ready to use. No manual installs, no PATH
pain, no "first clone five repos and read the README".

## The idea

A package should bring value the moment it's downloaded. If a shard ships a
binary — a CLI tool, a code generator, a formatter — installing it should be
as simple as installing a gem:

| Ruby                  | Crystal with carat                  |
| --------------------- | ----------------------------------- |
| `gem install rubocop` | `carat install crystal-tools/linter` |
| `rubocop` just works  | `linter` just works                  |

carat treats `binaries:` in `shard.yml` as a first-class delivery format:
the binary **is** the package. Libraries keep working the usual way —
`carat install` inside a project delegates to `shards install`.

## Quick start

```bash
carat install owner/repo        # from GitHub: owner/repo shorthand
carat install name              # bare name → github.com/<name>/<name>
carat install https://github.com/owner/repo.git
carat install git@gitlab.com:owner/repo.git   # any git host (GitLab, Gitea,
                                              # sr.ht, ...), https or ssh
carat install ssh://git@git.example.com/owner/repo.git
carat install ~/code/my-tool    # local checkout
carat install .                 # the shard in the current directory — global
                                 # install while developing it locally
```

Sources are resolved in that order; the built binaries are the same in every
case.

**Private repositories** need no special carat options: authentication is
delegated to `git` itself, exactly like a `shards` `git:` dependency — ssh
keys, a credential helper or an https token all work. For an https repo where
git would prompt for a username/token, carat passes the prompt through to
your terminal.

## Commands

| Command                  | Behavior                                                            |
| ------------------------ | ------------------------------------------------------------------- |
| `carat install <src>`    | Global install: clone → release build → binaries in `~/.carat/bin`. Resolves like shards: the latest release tag when the repo has tags, otherwise the default branch HEAD |
| `carat install head <src>` | Always the default branch HEAD (fresh master, experimental): pinned per commit (`version+git.commit.<sha>`), so `carat update head` follows every push |
| `carat install <src> --version 1.1.0` | Install a specific release tag (like `gem install gem --version`); fails with the list of available versions if the tag is missing |
| `carat install .`        | Global install of the shard in the current dir (local development)  |
| `carat install`          | In a project: delegates to `shards install`, builds `binaries:` into `./.carat/bin` |
| `carat update <src>`     | Update if the remote identity is newer (tag: semver decides; head: any new commit) |
| `carat user remove <name>` | Uninstall a user-scope shard: binaries from `~/.carat/bin`, examples, GUI apps with their launchers, the source store and version pointer |
| `carat system remove <name>` | Same for a `--system` install: binaries from `/usr/local/bin` (`%ProgramFiles%\carat\bin` on Windows); examples, apps and the store are cleaned the same way. Needs root/Administrator |
| `carat update head <src>` | Re-resolve the default branch HEAD and rebuild                     |
| `carat update`          | In a project: delegates to `shards update`, rebuilds `./.carat/bin` |
| `carat dev install`     | Like `install`, but builds with a plain `crystal build` (no `--release`): faster codegen for development iteration |
| `carat dev update`      | Same for `update`                                                   |
| `carat only install`    | Like `install`, but only runs `shards install` — no binary build (drop-in `shards install` compatibility) |
| `carat only update`     | Same for `update` (`shards update` only)                            |
| `carat shards install`  | Synonym of `carat only install`                                     |
| `carat shards update`   | Synonym of `carat only update`                                      |
| `carat exec <cmd> [args]`| Like `bundle exec`: runs `<cmd>` with `./.carat/bin` prepended to PATH |
| `carat bump [patch\|minor\|major\|<version>]` | In a shard directory: set `version:` in `./shard.yml`, commit `Bump version to X` and tag `vX` — the pair carat later installs by, produced by one tool (like `npm version`). No argument: calendar version `YYYY.MM.DD` (first bump of the day) / `YYYY.MM.DD.N` (next; N counted over local and remote tags) — refused unless the current version is a calendar version too (major > 2000), so the scheme is never switched silently. `patch\|minor\|major`: semver step from the current version — refused for calendar versions. `<version>`: explicit — the only way to switch the scheme. `--dry-run` prints the plan; `--no-commit` keeps the edit uncommitted (implies `--no-tag`); `--no-tag` skips the tag; `--push` also pushes the branch and the tag to origin — nothing is pushed otherwise |
| `carat deploy [src] [target]` | Build and deploy a daemon shard to a Linux server over ssh: versioned releases + `current` symlink + systemd units for `daemon:` binaries. `src`: the current directory (default), a local directory or a git source (`owner/repo` \| git URL) resolved like install — no checkout needed. Target: `user@host[:port]` or a server name from `deploy.yml` of the deployed shard; without a target — the single server defined there. Needs root or passwordless sudo on the server — fails fast, before the build |
| `carat deploy rollback [target]` | Point `current` at the previous release and restart the services |
| `carat logs [target]` | Last 200 `journalctl` lines of each deployed service |
| `carat status [target]` | `systemctl status` of the deployed services + the current release |
| `carat self install`     | Install-or-update carat itself from the canonical repo (`OrelSokolov/carat.cr`); `carat self update` is the same thing |
| `carat completion install` | Install shell autocompletion (bash / fish / zsh)                       |

Both `install` and `update` accept:

- `--with-examples` — also build the optional `examples:` section (see below)
- `--build` — skip prebuilt release binaries: always compile from source
  (see [Prebuilt binaries](#prebuilt-binaries-release-assets))
- `--system` — install binaries into the system directory instead of
  `~/.carat/bin`: `/usr/local/bin` on Linux/macOS (on PATH by default),
  `%ProgramFiles%\carat\bin` + the machine PATH on Windows. Requires
  root/Administrator; without the rights carat fails fast — before any
  clone or build — with a clear error. The version store stays in
  `~/.carat/shards`, so `carat update` keeps working.

`install` also accepts `--version <ver>` (space or `=` form): install a
specific release tag instead of the latest — `carat install owner/repo
--version 1.1.0`, like `gem install gem --version`. The tag name is
normalized through semver (`v1.1.0` matches `1.1.0`); if there is no such
tag, carat fails with the list of available versions. Combine with
`--system` as usual, and remove later with `carat user remove <name>` /
`carat system remove <name>`.

## Make your shard instantly installable

Add a `binaries:` section to shard.yml — carat's delivery contract. The
simplest form is a list (entrypoints default to `src/<name>.cr`):

```yaml
binaries:
  - hello_binary
```

The full form covers real-world builds — custom main files, native
prebuild steps, compiler and linker flags that differ per OS:

```yaml
binaries:
  widgets_gallery:
    main: examples/widgets_gallery.cr    # any file, not just src/
    prebuild: rake build:native          # native build step, run in the shard root first
    flags:                               # crystal build flags
      "*": [--something]
      darwin: [-DUSE_METAL=0]
    link_flags:                          # linker flags, per-OS selectors
      "*": [-Llib]
      linux: [lib/libfoo.a]              # explicit archive — ld order safe
      windows: [/LIBPATH:lib]
```

`prebuild:` is either a plain command string or the same per-OS selector
mapping as `flags:`/`link_flags:` — useful when the native step is OS-bound
(unix shells out to bash, Windows runs a native `.bat`):

```yaml
binaries:
  tool:
    prebuild:
      windows: scripts\build_native.bat   # no bash required on Windows
      "*": bash scripts/build_native.sh   # linux and darwin
```

### Shared keys: `all:` and `each:`

In the mapping form two reserved keys control the whole section — no need
to repeat the same spec on every binary:

```yaml
binaries:
  all:                      # ONCE per section, before any binary is built
    prebuild: rake build:native
  each:                     # defaults for EVERY binary (own keys override)
    flags: [-DSOME=1]
  hello: {}                 # gets each:'s flags, all:'s prebuild already ran
  widgets_gallery:
    main: examples/widgets_gallery.cr
  tool:
    flags: [-DOTHER=1]      # own flags win over each:'s
```

- `all:` — the section-wide step: its `prebuild` runs **one time** before
  the section's builds (the shared native step — not once per binary), its
  `flags`/`link_flags` are the base for every binary.
- `each:` — per-binary defaults: `prebuild` runs before **each** binary,
  `flags`/`link_flags` apply to each unless the binary overrides them.
- Precedence: the binary's own keys > `each:` > `all:`. Neither key is a
  binary itself.

Dependencies declared in `dependencies:` are resolved automatically: a
global install runs `shards install` in the stored copy before building,
so shards with dependencies install as smoothly as dep-free ones.
`prebuild:` stays for native build steps (rake/cmake/make), not for
dependency resolution.

Every `crystal build` runs with `SHARD_VERSION` in the environment — the
version carat resolved: the release **tag name** for a tagged install (the
same thing CI injects into release builds), `version+git.commit.<sha>` for
a HEAD install, the shard.yml version for a local directory. A shard can
embed its version at compile time, no git required in the build tree:

```crystal
VERSION = {{ env("SHARD_VERSION") || "0.0.0-dev" }}
```

This is how a binary built by carat reports a real version instead of a
dev placeholder: carat never runs the project's rake/Makefile version
steps, and `git describe` in a shallow clone can pick a sibling tag on
the same commit — the build tree is simply not a reliable version source.

Selector resolution follows crosspack's `hosts:` rules: exact OS family
(`linux` / `darwin` / `windows`), then `*` — first hit wins. A plain list
instead of a mapping applies to every OS. The same holds for `prebuild:`:
a plain string runs on every OS, a mapping selects by OS. Relative paths
in `link_flags` are resolved against the shard root (mold/ld do not open
relative `--link-flags` paths).

Version resolution mirrors `shards`: a `carat install`/`carat update`
picks the **latest release tag** of the repository (produce the tag and the
matching `version:` in shard.yml together with `carat bump`, like
`npm version`; by hand: `git tag v1.2.0 && git push --tags`); untagged repos
ride the default branch HEAD. `carat install head <src>` / `carat update head <src>` always
track fresh master — useful for experimental work-in-progress — with the
install pinned per commit (`version+git.commit.<sha>`, the shard.lock
notation), so updates follow every push even without a version bump.
`carat self` tracks master this way (the canonical repo isn't tagged per
release). Version resolution itself needs no releases page and no install
scripts — and when a release does ship prebuilt binaries, carat uses them
(see [Prebuilt binaries](#prebuilt-binaries-release-assets)).

`shards` ignores the extra `binaries:` key, so the shard stays a perfectly
normal shard — `shards install` / `shards build` keep working (verified
with shards 0.20).

### Optional examples: `examples:`

`examples:` is the same contract as `binaries:` (list or full mapping
form), but for demo/sample binaries. It is **never built by default** —
recursive installs would balloon quickly — only on demand:

```bash
carat install owner/repo --with-examples   # global: binaries in ~/.carat/bin,
                                           # examples in ~/.carat/examples
carat install --with-examples              # project: examples in ./.carat/examples
```

```yaml
examples:
  widgets_gallery:
    main: examples/widgets_gallery.cr
```

Example binaries land in a separate dir (`~/.carat/examples` /
`./.carat/examples`), so they never pollute your PATH.

### Desktop apps: `launchers:` and `assets:appicon:`

A binary with a `launchers:` mapping is a desktop application, not just a
CLI tool — carat gives it desktop presence beyond the PATH entry:

```yaml
assets:
  appicon: assets/icon.png     # or .svg — the app icon, any path in the shard

binaries:
  myapp:
    launchers:
      menu: true               # application menu entry
      desktop: true            # shortcut on the desktop (in addition)
      args: [--no-dir]         # launcher command arguments (see below)
  helper: {}                   # regular CLI binary, business as usual
```

The three launcher flags:

| Flag | Default | Meaning |
| ---- | ------- | ------- |
| `terminal` | `true` | The usual carat install: binary in `~/.carat/bin`, on PATH. `false` moves it off the PATH into its own app dir (`~/.carat/apps/myapp/bin/`) — for pure-GUI apps |
| `menu` | `false` | Entry in the application menu: XDG `.desktop` on Linux, Start Menu shortcut on Windows, `.app` bundle in `~/Applications` on macOS |
| `desktop` | `false` | Shortcut on the user's desktop, **in addition** to the menu entry — not instead of it |

`args:` (optional) adds command arguments to the native launchers —
`Exec=` in the `.desktop`, `Arguments` in the `.lnk`, `CFBundleArguments`
in the bundle's Info.plist. A string is split on whitespace
(`args: --no-dir --theme Dark`), a list carries each element as one
verbatim token (`args: ["--msg", "keep this together"]`). The terminal
binary on PATH gets no arguments — you pass those yourself. Typical use:
launching a GUI editor folderless, when the launcher's cwd (`$HOME`,
often a huge directory) would otherwise become its workspace.

On install, icons land in `~/.carat/apps/myapp/icons/` and the native
launchers are generated for the platform:

| Platform | `menu` | `desktop` | Icon |
| -------- | ------ | --------- | ---- |
| Linux (any distro) | `~/.local/share/applications/myapp.desktop` | `~/Desktop/myapp.desktop` (XDG_DESKTOP_DIR) | PNG/SVG as-is |
| Windows | Start Menu `.lnk` | Desktop `.lnk` | `.ico` built from the PNG |
| macOS | `~/Applications/Myapp.app` | symlink on the Desktop | `.icns` built from the PNG |

Two things keep this simple:

- The icon format is verified by **magic bytes** (marcel.cr port) — PNG or
  SVG only, a mislabeled file fails the install with a clear error.
- **No conversion pipeline**: `.ico` and `.icns` are containers that
  accept a PNG payload as-is (Vista+ / modern macOS), so carat wraps the
  bytes itself; on Linux `.desktop` accepts PNG/SVG paths directly. SVG
  sources work on Linux as-is; on Windows/macOS they need a rasterizer
  carat doesn't ship — the shortcut is created without an icon.

The application knows **nothing** about carat: its read-only assets (if
any) live next to the binary in the app dir — the portable-app
convention, resolved relative to the executable — and writable data
belongs in the platform user dirs (`XDG_DATA_HOME`, `%APPDATA%`), not in
carat's layout. Launchers reference absolute paths, so `carat update`
regenerates them on every version change.

### Dynamic libraries: `libs:` (system / ship)

A binary may depend on dynamic libraries. carat knows exactly two kinds
and handles them differently — there is no third:

```yaml
binaries:
  kodkod:
    main: src/kodkod.cr
    libs:                            # per-OS selectors, like flags:; honors all:/each:
      system:                        # must already exist on the host — checked BEFORE the build
        linux:  [libsqlite3.so.0]    # the name the binary will ask the loader for (soname)
        darwin: [libsqlite3.dylib]   # a bare name gets the platform prefix: sqlite3 -> libsqlite3.dylib
      ship:                          # files copied NEXT TO the binary — three kinds of entries:
        windows: [ext/kodkod_rec.dll, sqlite3.dll, ext/*gigastt_ffi*]
        "*":     [ext/libkodkod_rec.so]
```

A `ship:` entry is one of three things:

- a **path** (`ext/kodkod_rec.dll`) — a file of the shard, copied next to
  the binary. Missing → the install fails (author error).
- a **name** (`sqlite3.dll`) — a *requirement*: the file must end up next
  to the binary, and something other than the shard provides it — Crystal's
  `copy_dlls` for a link-time DLL, or a prebuilt release archive. carat
  verifies this **before** placing anything: nothing provided it → the
  install fails with `libs.ship requires sqlite3.dll next to the binary`;
  a prebuilt archive lacking it is rejected and carat builds from source.
  A declaration and reality never drift silently.
- a **glob** (`ext/*gigastt_ffi*`) — optional: whatever matches is shipped,
  nothing matching is fine.

| `libs:`               | Binary lives in                 | PATH entry                                        |
| --------------------- | ------------------------------- | ------------------------------------------------- |
| none / only `system`  | `~/.carat/bin/<name>`           | the file itself (as always)                       |
| has `ship` for your OS | `~/.carat/shards/<name>/bin/`  | Unix: symlink in `~/.carat/bin`; Windows: the directory is added to the PATH |

- **`system:`** is probed the same way the application will load it
  (`dlopen` / `LoadLibraryW`) before dependencies are installed or
  anything is compiled. A missing one is a hard error with the loader's
  own explanation — carat refuses to install a package that cannot start:
  `kodkod: binary kodkod requires system library sqlite3.dll — install it first`.
- **`ship:`** files are placed next to the executable. On Windows,
  link-time DLLs that Crystal copied next to the exe during the build are
  shipped automatically (`ship (auto): sqlite3.dll`) — declare them by
  name anyway, so a build that stops producing them fails loudly. The
  binary moves to its own shard directory
  so DLLs of different shards never collide by name in `~/.carat/bin`.
  Windows has no rpath — but the executable's directory is the **first**
  DLL search path, so the app needs to know nothing about carat. On
  Unix carat adds an rpath to the executable's directory at link time
  (`$ORIGIN` / `@loader_path`; the loader resolves the symlink, so it
  works through `~/.carat/bin` too) — this covers both link-time
  libraries and `dlopen` by name. On Windows the shard directory is
  added to the user PATH (machine PATH for `--system`); `carat remove`
  removes the entry again. Launchers point at the real executable and
  set its directory as the working directory, so relative paths work
  under a desktop launcher too.
- Project mode (`./.carat/bin`) and `carat deploy` (the release
  directory) put `ship` files next to the binary directly — one project,
  no name collisions.

Author's side of the contract (carat cannot fix these for you):

- macOS link-time `.dylib` must be built with `-install_name @rpath/<name>.dylib`,
  otherwise the executable remembers the absolute path of your build machine.
- Linux link-time `.so` must be shipped under its SONAME (`libfoo.so.1`) —
  that is the name recorded in the executable.
- Resolve your own assets relative to `File.realpath(Process.executable_path)`:
  on macOS `Process.executable_path` may return the symlink in `~/.carat/bin`.
- Prebuilt release archives: ship the libraries next to the binary (or
  in a `lib/` directory) — carat installs them together.

### Deploy: daemons on a server

A binary with a `daemon:` mapping is a system service, not a CLI tool —
`carat deploy` ships it to a Linux server in one command: build locally,
scp, capistrano-style versioned releases and a systemd unit. The server
needs only ssh and systemd — no crystal, no git, no toolchain.

```yaml
# shard.yml — daemon: is a property of the binary, like launchers:
binaries:
  myapp:
    daemon:
      args: [--config, app.toml]   # ExecStart arguments (string split on
                                   # whitespace / list of verbatim tokens)
      description: My service      # Description= of the unit
      restart: on-failure          # Restart= of the unit
```

Servers are named in `deploy.yml` next to `shard.yml` — only for named
targets; `carat deploy user@ip` works without any file:

```yaml
# deploy.yml
servers:
  production:
    host: 203.0.113.10       # ip or domain
    user: deploy             # default root
    port: 22                 # default 22
    path: /opt/myapp         # default /opt/<shard-name>
```

`user@host` is not a secret (authentication is ssh keys, like a git
remote) — Capistrano commits `config/deploy/*.rb` the same way.

```bash
carat deploy production     # = carat deploy deploy@203.0.113.10
carat deploy root@1.2.3.4:2222
carat deploy OrelSokolov/echo-server.cr user@ip   # git source, no checkout
carat deploy /path/to/checkout user@ip            # local directory
carat deploy rollback      # current -> previous release + restart
carat logs production      # journalctl tail of every deployed service
carat status production    # systemctl status + current release
```

The `src` is resolved like `carat install` (owner/repo | git URL |
local directory): the latest release tag, otherwise the branch HEAD,
shallow-cloned — the clone is disposed of after the deploy. The release
identity follows the resolution: a tag deploys as `1.3.0`, HEAD as
`0.1.0+git.commit.a1b2c3d4e5`. Named servers are looked up in the
deploy.yml **of the deployed shard**, so a repository can carry its own
deployment targets.

What happens on `carat deploy`:

1. **Fail fast** — ssh connectivity and write rights (`root` or
   passwordless `sudo -n`) are checked *before* the local build, like
   `--system` does.
2. **Build locally** — every `binaries:` entry, with the normal carat
   machinery (flags, prebuild, dependency shards). Only Linux ELF
   binaries are accepted: there is no cross-compilation, deploy from a
   Linux host of the server's architecture.
3. **Release** — binaries land in `<path>/releases/<identity>/`
   (identity = shard version + git commit, the shard.lock notation);
   scp goes to `/tmp` first when the login user is not root.
4. **Unit** — one systemd unit per `daemon:` binary,
   `ExecStart=<path>/current/<name>`: the unit references the `current`
   symlink, so an update never rewrites it. The unit is re-uploaded
   only when its content changed.
5. **Activate** — atomic symlink switch (`ln` + `mv -T`), `systemctl
   enable`, `systemctl restart`, then `is-active` verification with a
   journal tail right in the output if the service failed to start.
   The last 5 releases are kept (rollback material).

```
/opt/myapp/
  releases/
    1.2.0+git.commit.a1b2c3d4e5/
    1.3.0/
  current -> releases/1.3.0
```

Non-goals, deliberately: ports/firewall (the server owns them), nginx,
asset trees, multi-host, zero-downtime — this is a parachute drop for a
self-contained binary, not a deploy platform. `daemon:` binaries in a
plain `carat install` are just regular binaries (the key is ignored).

### Build flags from dependencies

A shard's binaries often link C libraries through binding shards. A
**dependency** may declare top-level `flags:` / `link_flags:` in its own
shard.yml (same per-OS selector format), and carat applies them when
building binaries of any shard that depends on it:

```yaml
# lib/some_binding/shard.yml
name: some_binding
version: 1.0.0
flags:
  "*": [-DSOME_BINDING=1]
link_flags:
  linux: [-lsome]
```

Flags are collected recursively from `lib/**/shard.yml` (populated by
`shards install`; in global installs — by a `prebuild:` step), merged
with the binary's own flags and deduplicated (own flags first, order
preserved). The merged list is printed during the build, so what the
compiler actually received is always visible. `shards` ignores these
keys, so the dependency stays a normal shard.

### Prebuilt binaries: release assets

If the repository ships prebuilt binaries on a **GitHub release tag**,
carat downloads them instead of compiling — no local Crystal toolchain
needed:

```
$ carat install owner/tool
Installed prebuilt tool 1.2.0 from tool-1.2.0-linux-x86_64.tar.gz (linux/x86_64)
```

This is pure auto-detection — no keys in shard.yml. On every **tagged**
GitHub install carat looks through the release assets for one matching
your platform, by convention:

```
{name}-{version}-{os}-{arch}.tar.gz | .zip
      os: linux | macos | windows
      arch: x86_64 | arm64 | universal (macos)
```

Matching is tolerant (tokens in any order and case, separators `-_.`):
synonyms `darwin`≈`macos`, `amd64`/`x64`≈`x86_64`, `aarch64`≈`arm64`,
version with or without `v` — or missing altogether. If the author's
CI matrix had a cell for your platform, carat finds its artifact:

```
tool-1.2.0-linux-x86_64.tar.gz   # canonical
tool-darwin-amd64.tar.gz         # synonyms
Tool_1.2.0_x64_Linux.zip         # free form
tool.exe                         # bare Windows binary
```

Safety rails — prebuilt can never break an install:

- Anything wrong — no release, no matching asset, an ambiguous match
  (two equal candidates, e.g. plain and `-bundled` variants), checksum
  mismatch, archive without the expected binary — carat prints one line
  and **falls back to compiling from source**, exactly as before.
- musl-tagged Linux assets are skipped in favor of glibc ones (a
  dynamic musl binary won't run on a glibc distro); musl-only releases
  build from source.
- The archive must contain each binary named as in `binaries:` (`.exe`
  accepted on Windows); it is verified by magic bytes like a local
  build and gets the usual overwrite WARNING + audit log.
- If the release also ships `{asset}.sha256`, the archive checksum is
  verified before install.

Scope: tagged GitHub installs of release builds. `carat install head`,
local directories, non-GitHub hosts and `carat dev` always build from
source. `GITHUB_TOKEN` / `GH_TOKEN` in the environment is used for
private repos and rate limits. To force compilation: `carat install
owner/repo --build`.

#### Shipping prebuilt binaries (for authors)

Publish release assets for the matrix you actually test — one archive
per `os`/`arch`, binary inside named as in `binaries:`:

```yaml
# .github/workflows/release.yml
name: release
on:
  push:
    tags: ["v*"]
jobs:
  build:
    strategy:
      matrix:
        include:
          - { os: ubuntu-latest,  target: linux-x86_64 }
          - { os: macos-latest,   target: macos-universal }
          - { os: windows-latest, target: windows-x86_64 }
    runs-on: ${{ matrix.os }}
    steps:
      - uses: actions/checkout@v4
      - uses: crystal-lang/install-crystal@v1
      - run: shards install
      - run: crystal build --release src/tool.cr -o tool
      - run: tar czf tool-${{ github.ref_name }}-${{ matrix.target }}.tar.gz tool
      - uses: softprops/action-gh-release@v2
        with:
          files: tool-*.tar.gz
```

(zip instead of `tar czf` on Windows.) After that `carat install
you/tool` installs in seconds on every platform you build for. Linux
note: build on the oldest Ubuntu you support — glibc is
forward-compatible — and don't name the archive `musl` unless the
binary is static.

## What happens on install

1. **Fetch** — the source is resolved like shards resolves a git dependency:
   the latest release tag when the repo has one (cloned at that tag,
   `--depth 1`), otherwise the default branch HEAD; local directories
   are copied as-is.
2. **Store** — sources are archived at `~/.carat/shards/<name>/<version>/`
   with a `current` version pointer, so installed versions are inspectable
   and switchable later.
3. **Resolve** — shards with `dependencies:` get a `shards install` run
   in the stored copy (the compiler resolves bare requires from lib/).
4. **Build** — on tagged GitHub installs carat first tries **prebuilt
   release assets** (see above); otherwise every `binaries:` entry is
   compiled with
   `crystal build --release` from the stored copy and validated by magic
   bytes (ELF / Mach-O / PE) before it's allowed into the bin dir.
   Entries build in a worker pool: concurrent `crystal build` processes
   scale ~N in wall-clock, and the pool width is derived from the
   machine's current state (CPU cores, `MemAvailable` / the peak
   compiler RSS measured while the first build warms its cache slot):
   `workers = min(cores, MemAvailable * 0.7 / peak_rss, 8)`. Before
   handing out each next job a gate re-checks free RAM and stalls the
   queue when it runs low, and a build that still died (an OOM is
   exit 137 / SIGKILL) is retried once sequentially. Each worker keeps
   its own persistent compiler cache (`<shard>/.carat/cache/jN`) —
   concurrent compilers race on the shared `~/.cache/crystal`. Set
   `CARAT_JOBS=N` to bypass the adaptive sizing (benchmarks, A/B runs).
5. **Link** — the compiler writes into a private staging directory; only
   the validated executable (and its `libs: ship:` files, see
   [Dynamic libraries](#dynamic-libraries-lib-system--ship)) is moved
   into the destination with a replace dance that also works over a
   running executable. Overwriting an existing binary always prints
   `WARNING: OVERWRITING WITH NEW BINARY` and is recorded in the audit
   log (`~/.carat/logs/carat.log`), so silent hijacking of your PATH is
   impossible. (Global installs only — project rebuilds into `./.carat/bin`
   stay quiet: overwriting your own build is the normal dev loop.)

## Layout

```
~/.carat/bin/                    global binaries (entry points only)
~/.carat/examples/               global example binaries (--with-examples)
~/.carat/apps/<name>/            GUI apps (app:): binary + icons + manifest
~/.carat/shards/<name>/bin/      binaries with libs.ship: exe + its libraries together
                                 (Unix: symlink from ~/.carat/bin; Windows: dir on PATH)
~/.carat/shards/<name>/<identity>/ source store (tag: 1.2.3; HEAD: 1.2.3+git.commit.a1b2c3d4e5)
~/.carat/shards/<name>/current   installed version pointer
~/.carat/logs/carat.log          install/overwrite/update audit log
~/.carat/tmp/                    staging for clones and builds (empty between runs)
./.carat/bin/                    project binaries (carat install / carat exec)
./.carat/examples/               project example binaries (--with-examples)
./.carat/cache/jN/               per-worker crystal compiler caches (build pool)
```

Only self-contained binaries ever go into the bin dir — no assets, no
wrappers, no PATH pollution. The one exception is a binary's own runtime
libraries (`libs: ship:`), and those live with it in `shards/<name>/bin/`,
never in `bin/`.

## Shell autocompletion

```
carat completion install
```

- **bash** — registers `complete -C carat carat` in the XDG bash-completion
  dir (`~/.local/share/bash-completion/completions/`): no rc edits, live on
  the first TAB in a new shell.
- **fish** — writes `~/.config/fish/completions/carat.fish` (when fish is
  installed).
- **zsh** — prints a two-line `bashcompinit` snippet for `~/.zshrc`.

What completes:

- `carat <TAB>` — subcommands (`install`, `update`, `user`, `system`, `exec`,
  `completion`, `--help`, `--version`)
- `carat exec <TAB>` — the binaries of the current project (`./.carat/bin`):
  `carat` itself is excluded, and only the first argument is completed —
  the words after it belong to the launched program, and a fully typed
  word is never re-offered (no duplicate inserts on repeated TABs)
- `carat update <TAB>` — globally installed shards
- `carat user remove <TAB>` / `carat system remove <TAB>` — globally
  installed shards

## Installing carat

No packages, no sudo — carat is a plain console binary:

```bash
git clone https://github.com/OrelSokolov/carat.cr.git && cd carat.cr
rake install
```

`rake install` builds the release binary, copies it to `~/.carat/bin` (the
first binary there is carat itself) and appends `~/.carat/bin` to your PATH
— `~/.bashrc` / `~/.zshrc` on Unix, the user PATH on Windows. Idempotent:
run it as many times as you like.

On a fresh host without a toolchain, [crosspack](https://github.com/OrelSokolov/crosspack)
sets it up first: `gem install crosspack && crosspack deps`.

After that, carat updates itself like any other shard:

```bash
carat self update        # = carat update OrelSokolov/carat.cr;
                          # carat self install does the same (install-or-update)
```

Rebuilding over the running binary is safe (build-to-temp + rename).
On Windows a running exe cannot be replaced, so for every other
installed app `carat update` refuses while the app is running —
`kodkod.exe is running (PID 1234): close it and rerun` — the check runs
before the build, and carat never kills anything itself (an editor may
hold unsaved buffers). On macOS/Linux the rename is atomic and the old
process keeps the old inode, so there is no such check.

## Status and roadmap

v0.1 focuses on the core promise: gems-style install of binary shards from
GitHub and local checkouts.

Next:

- Shardbox lookup for bare names, `carat use <name>@<ver>` version switching
- `carat list`
- Full dependency resolution on a fork of shards — carat as the single
  package manager replacing it

## License

MIT — see [LICENSE](LICENSE).
