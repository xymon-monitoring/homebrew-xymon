# homebrew-xymon

A [Homebrew](https://brew.sh/) tap for [Xymon](https://xymon.com/) on macOS:
a **server** formula and a **client** formula.

## Quick start

**1. Install** the client on every Mac, and the server on the one that
collects; the server requires the client, which monitors the server's own
host:

```sh
brew tap xymon-monitoring/xymon
brew install xymon-monitoring/xymon/xymon-server   # server; brings in xymon-client
brew install xymon-monitoring/xymon/xymon-client   # client only
```

**2. Configure** under `$(brew --prefix)/etc`; see
[Where things live](#where-things-live) for what survives an upgrade:

```sh
$EDITOR "$(brew --prefix)/etc/xymon/hosts.cfg"                # server: the hosts to monitor
$EDITOR "$(brew --prefix)/etc/xymon-client/xymonclient.cfg"   # client: XYMSRV, your server
```

**3. Start.** `brew services start` starts it now and registers it with
launchd, so it starts at every login and is restarted if it dies:

```sh
brew services start xymon-client      # on a server and on a client alike
```

One service on every Mac, the client formula's. While `xymon-server` is
installed it runs the server, which runs the client for its own host;
otherwise it runs the client alone. The server formula has no service of its
own, so a server cannot report twice. This is the layout of
[xymon-rpm](https://github.com/xymon-monitoring/xymon-rpm/blob/main/docs/deployment-strategies.md),
with one difference: Homebrew runs nothing of a formula's when another is
installed or removed, so the role changes at the next restart of the
service, which is yours to do (below).

As a client, the service first waits until its server (`XYMSRV`) answers, so
the report after a boot is not lost to a network still coming up, and starts
anyway after 90 seconds. `XYMONCLIENT_WAIT="N"` in `xymonclient.cfg` sets
another limit, `0` none.

A headless Mac that must monitor with nobody logged in needs either automatic
login (System Settings → Users & Groups) or `sudo brew services start`, which
registers a system-wide daemon running as root, whose files under
`$(brew --prefix)/var` are then root-owned.

The server's web pages need an HTTP server with CGI, which the formula leaves
to you; `brew info xymon-server` prints the Apache setup, the shared-memory
sysctls xymond needs, and how to create the password file the secure pages
require.

```sh
brew services info xymon-client       # running?
brew services restart xymon-client
brew services stop xymon-client       # stop, and drop the auto-start
brew services run xymon-client        # run now only, no auto-start
```

**4. Upgrade.** The service keeps running the old binaries until restarted:

```sh
brew upgrade xymon-monitoring/xymon/xymon-server
brew services restart xymon-client
```

**To turn a server back into a client**, keep the client first: it came in as
the server's dependency, and `brew uninstall` removes a dependency nothing
needs any more.

```sh
brew install xymon-client
brew uninstall xymon-server
brew services restart xymon-client    # the service now runs the client alone
```

**To turn a client into a server**, the other way round:

```sh
brew install xymon-monitoring/xymon/xymon-server
brew services restart xymon-client    # the service now runs the server
```

**From a revision that bundled its own client** (before revision 1 of
`xymon-server`), `brew upgrade` brings in `xymon-client`. The bundled client's
config, `etc/xymon/client`, is no longer read: carry what you changed there
over to `etc/xymon-client`, then delete it and `var/xymon/client`. If the
upgrade fails, `brew uninstall xymon-server` and install it again; config and
data are kept.

**From a revision whose server had a service of its own** (the same revision
1), stop that service and start the one service; until the old one is
stopped the new one cannot run, port 1984 being taken:

```sh
brew services stop xymon-server
brew services start xymon-client
```

The service's own output is now in `var/log/xymon/xymonlaunch.out` and
`.err` on a client too, where it was `clientlaunch.out` and `.err`.

**5. Uninstall** keeps your config and data for a later reinstall:

```sh
brew services stop xymon-client
brew uninstall xymon-server           # takes xymon-client with it, unless installed on its own
```

For a complete removal, also:

```sh
rm -rf "$(brew --prefix)/etc/xymon"        # server config
rm -rf "$(brew --prefix)/etc/xymon-client" # client config
rm -rf "$(brew --prefix)/var/xymon"        # server data
rm -rf "$(brew --prefix)/var/xymon-client" # client state
rm -rf "$(brew --prefix)/var/log/xymon"    # logs
rm -rf "$(brew --prefix)/var/run/xymon"    # pidfiles and sockets (server, from Xymon 4.3.32)
brew untap xymon-monitoring/xymon
```

## Where things live

The binaries are in the keg. The client's, `opt/xymon-client/bin`, are linked
into `$(brew --prefix)/bin`, so `xymon`, `xymoncmd` and `xymonlaunch` are in
`PATH` on every Mac; the server's, `opt/xymon-server/server/bin`, are not.
Everything that must outlive
the keg is outside it; the config, the data, the server extensions and the
client's directories are
reached from the keg through symlinks, the logs are written there directly:

| | server | client |
|---|---|---|
| config | `etc/xymon`, and the client's `etc/xymon-client` | `etc/xymon-client` |
| data: RRDs, history, xymond's checkpoint | `var/xymon` | |
| the server extensions, `server/ext` | `var/xymon/ext` | |
| host notes and reports: `server/www/notes`, `html`, `rep`, `snap`, `periodic` | `var/xymon/www` | |
| the client's `ext`, `local`, `logs`, `tmp` | `var/xymon-client` | `var/xymon-client` |
| logs | `var/log/xymon` | `var/log/xymon` |
| pidfiles and sockets, from Xymon 4.3.32 | `var/run/xymon` | |

All under `$(brew --prefix)`. A config file you edited keeps your version at an
upgrade, with the new upstream one beside it as `*.default`; one you never
edited is replaced. Not in a drop-in directory (`tasks.d`, `hosts.d`, ...):
Xymon reads every file there, a `*.default` or a `*.bak` included, so an
edited file gets none beside it, and a backup of one belongs outside it.

The logs are rotated once a day by a Xymon task (`tasks.d/rotatelogs.cfg` on
the server, `clientlaunch.d/rotatelogs.cfg` on the client): past 10 MiB a log
is copied, gzipped and truncated, and five copies are kept.

The formulae create no `xymon` system user and touch no web server. The
client sends its raw data for the server to analyse, as any Xymon client; with
`--with-local-analysis` the Mac judges its own thresholds instead.

## Try the next release (preview)

`xymon-server-preview` and `xymon-client-preview` install the latest preview of
the next Xymon release: `main` plus the pull requests left for that release,
from [xymon-experimental](https://github.com/xymon-monitoring/xymon-experimental/releases).
Not all of them are reviewed yet: for testing, not production.

```sh
brew install xymon-monitoring/xymon/xymon-server-preview   # or: xymon-client-preview
brew services start xymon-client-preview
```

- They follow the next release on their own: a new preview of it, then the
  next milestone's once it is released. `brew upgrade`, then
  `brew services restart`, takes you to the newest.
- For a given milestone, each unreleased one with a published preview has
  `xymon-server-preview@<milestone>` and `xymon-client-preview@<milestone>`;
  `brew search '/xymon-.*-preview@/'` lists them. A later milestone holds the
  earlier ones' pull requests and more. A milestone's formulae go away once it
  is released.
- They keep config, data and logs of their own (`etc/xymon-preview`,
  `etc/xymon-client-preview`, `var/xymon-preview`, `var/log/xymon-preview`,
  `var/run/xymon-preview`),
  shared by every preview formula: a normal install's are left alone, and
  moving between milestones keeps your settings. Every Xymon formula of the
  tap conflicts with every other, except a server and the client it
  requires, so uninstall one to install another.
- Found a problem, or that it works? Say so on the pull request it is about,
  naming the preview (the page footers show it, e.g. `4.3.32-preview3`).

They are generated from the normal formulae by `scripts/gen-preview.rb`: edit
those, not the preview files. A daily workflow moves them to new previews,
after building and testing the ones that changed.

## When Xymon releases

The normal formulae pin the newest release; `--HEAD` builds the current `main`
instead. `.github/workflows/release.yml` looks once a day for a `rel-X.Y.Z` tag
newer than the pin and, finding one, pins both formulae to it
(`scripts/pin-release.sh X.Y.Z`: the url, the sha256 checked against the
release's own, and the preview formulae regenerated), builds both from the
tarball, runs their test blocks and the two live tests, and opens a pull
request with the results for a person to merge: a release can need a caveat
or a migration the pin does not carry.

## What CI checks

On every push and a weekly cron, on `macos-latest`: each normal formula from
its release tarball and from `--HEAD`, and each preview formula from its
tarball, are built, installed and their `test` blocks run, on a fresh install
and again after the keg is replaced. Then `tests/live-server.sh` starts the
one service's program, which must take the server role, and reads the
server's client's report back out of xymond; the server is then demoted as
above, and the checks are that the client stays and that the program now
takes the client role. `tests/live-client.sh` runs the client role against
that server, on one machine, and reads its report back the same way, after
checking that the role waits for a server that does not answer and starts at
its limit.

`tests/persist-etc.rb` checks, without building anything, what the config
helper leaves in `etc` across an upgrade: an edited file kept, with its
`*.default` at the top level and without one in a drop-in directory.

## Build the latest commit, or a branch

`--HEAD` builds the newest commit of `main`. A HEAD install does not notice new
commits by itself:

```sh
# upgrade these two only, when main has moved
brew upgrade --fetch-HEAD xymon-monitoring/xymon/xymon-client xymon-monitoring/xymon/xymon-server
# or rebuild them at the tip in any case
brew reinstall xymon-monitoring/xymon/xymon-client xymon-monitoring/xymon/xymon-server
```

Name both on a server, the client alone on a client: the server runs the
client formula's programs for its own host, and nothing makes Homebrew keep
the two at the same commit.

`brew reinstall` takes no `--HEAD`: it reuses the install receipt, which
already records it.

To build a branch, a fork, or an exact commit, edit the `head` line in your
tap checkout with `brew edit xymon-monitoring/xymon/xymon-server`:

```ruby
head "https://github.com/<fork>/xymon.git", branch: "<feature-branch>"     # follows the tip at each re-fetch
head "https://github.com/<fork>/xymon.git", revision: "<full-40-char-sha>"  # reproducible
```

then stop the service, clear the cached clone, which is keyed by formula and
not by repository, and rebuild:

```sh
brew services stop xymon-client
rm -rf "$(brew --cache)"/*xymon-server*
brew reinstall xymon-monitoring/xymon/xymon-server
brew services start xymon-client
```

When done, restore the formula and rebuild the same way:

```sh
git -C "$(brew --repository xymon-monitoring/xymon)" checkout -- .
```

Nothing else tells you which source a keg came from: the installed version is
`HEAD-<short-sha>` whatever repository and branch built it, and the only hint
of an edited tap is a warning from `brew update`. A left-over edit is sticky,
every later rebuild comes from the fork, so check before trusting an install:

```sh
grep -n '^  head ' "$(brew --repo xymon-monitoring/xymon)/Formula/xymon-server.rb"
```

## How the build works

Xymon's `configure` is interactive; the formulae answer it through environment
variables (`XYMON*`, `ENABLE*`, `CONFTYPE`, `USEXYMONPING`, …), with stdin from
`/dev/null` so a stray prompt falls back to its default, then
`make install PKGBUILD=1`, which skips the `chown` and user creation of a
system install, into the Homebrew prefix.
