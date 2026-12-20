class XymonServer < Formula
  desc "Xymon network and systems monitor (server)"
  homepage "https://xymon.com/"
  license "GPL-2.0-only"

  # The latest stable release; --HEAD builds the current main instead.
  url "https://github.com/xymon-monitoring/xymon/releases/download/rel-4.3.31/xymon-4.3.31.tar.gz"
  sha256 "09f297cf261634529b03b37a03816a9b501dc3757da2c9094e3791bfa544fa18"
  head "https://github.com/xymon-monitoring/xymon.git", branch: "main"
  # 1: the server requires xymon-client instead of bundling a client of its
  # own, and runs under xymon-client's service instead of one of its own.
  revision 2

  depends_on "c-ares"
  depends_on "openssl@3"
  depends_on "pcre2"
  depends_on "rrdtool"
  depends_on "fping"
  # For xymonnet's ldap:// and ldaps:// tests, which query a directory
  # server; without it only its port can be tested. As xymon-rpm builds.
  depends_on "openldap"
  # The server's own client, which tasks.cfg runs to monitor this host, is
  # xymon-client: prefix/client is a link to it (below). One client on every
  # Mac, with one configuration, etc/xymon-client, whichever role it has,
  # and one service, xymon-client's, which runs this server while this
  # formula is installed (lib/xymonlaunch-run).
  # A --HEAD server gets the stable client unless `brew install --HEAD
  # xymon-client` came first.
  depends_on "xymon-client"

  conflicts_with "xymon-server-preview", "xymon-server-preview@4.3.32",
                 "xymon-server-preview@4.3.34", "xymon-client-preview",
                 "xymon-client-preview@4.3.32", "xymon-client-preview@4.3.34",
                 because: "they install the same tools and run the same services"

  # These runtime dirs ship empty; keep Homebrew's Cleaner from pruning them.
  #   server/tmp -- redirected to the var tree at the end of install (it holds
  #     xymond's checkpoint), but the keg still needs the path to exist so the
  #     symlink has something to replace. Missing entirely, xymond_rrd dies
  #     every cycle ("Cannot bind to cache-control socket").
  #   server/www/{html,notes,rep,snap,wml} -- xymongen logs "Cannot read links
  #     in directory .../www/notes" and skips host notes when they are missing.
  #     All but wml are redirected to the var tree the same way, like
  #     server/tmp; the keg path has to exist for the symlink to replace.
  skip_clean "server/tmp", "server/www/html", "server/www/notes", "server/www/rep",
             "server/www/snap", "server/www/wml"
  # cgi-bin/cgi-secure hold cgiwrap hardlinked to every CGI name; keg
  # post-processing was observed dropping some of those hardlinks (e.g.
  # history.sh, eventlog.sh -> 404s), so keep the cleaner out entirely
  # rather than re-asserting a hardcoded name list that drifts upstream.
  skip_clean "cgi-bin", "cgi-secure"

  def install
    # configure.server is fully env-var driven (no stdin prompts) and requires
    # XYMONUSER to be a real OS user, so build as the invoking user.
    # PKGBUILD=1 makes `make install` skip the chown/chgrp/user-creation steps,
    # so everything lands cleanly under the Homebrew prefix with no root.
    # build/fping.sh (server-only probe) otherwise prompts "use fping? [Y/n]"
    # and blocks forever in a non-interactive build. Setting USEXYMONPING skips
    # that whole block and uses the external fping dependency.
    ENV["USEXYMONPING"]      = "n"
    ENV["USERFPING"]         = "#{Formula["fping"].opt_bin}/fping"
    ENV["ENABLESSL"]         = "y"
    # Homebrew's openldap, named: configure looks in a list of directories
    # that has the two default prefixes only, and where it finds no LDAP
    # library it builds without, silently. The test block reads the result.
    ENV["ENABLELDAP"]        = "y"
    ENV["USERLDAPINC"]       = Formula["openldap"].opt_include.to_s
    ENV["USERLDAPLIB"]       = Formula["openldap"].opt_lib.to_s
    ENV["XYMONUSER"]         = ENV["USER"]
    ENV["XYMONTOPDIR"]       = prefix.to_s
    ENV["XYMONHOSTURL"]      = "/xymon"
    ENV["CGIDIR"]            = "#{prefix}/cgi-bin"
    ENV["XYMONCGIURL"]       = "/xymon-cgi"
    ENV["SECURECGIDIR"]      = "#{prefix}/cgi-secure"
    ENV["SECUREXYMONCGIURL"] = "/xymon-seccgi"
    ENV["HTTPDGID"]          = "_www"
    ENV["XYMONLOGDIR"]       = "#{var}/log/xymon"
    # Pidfiles and sockets (xymond_rrd's rrdctl.*, what the extensions make)
    # in a directory of their own. Left unset, configure.server puts them
    # in XYMONLOGDIR, among the logs. 4.3.31 has no such setting and ignores
    # this: its pidfiles stay in the log directory.
    ENV["XYMONRUNDIR"]       = "#{var}/run/xymon"
    # The name this server goes by, which configure writes to
    # xymonserver.cfg, as XYMONSERVERHOSTNAME and XYMONSERVERWWWNAME, and to
    # hosts.cfg, as the one host it ships. The Mac's own name, as xymon-rpm
    # gives a new server its machine's: built as "localhost", every link in
    # an alert named localhost, which opens on this Mac alone. Taken once:
    # an install that is there keeps the name its xymonserver.cfg has,
    # "localhost" for one from before this, because its hosts.cfg, which the
    # admin edited and which is kept, lists the server under that name, and
    # under another the server's own client reports for a host xymond does
    # not know, and nothing is analysed. That also holds the name still
    # when the Mac's changes, as a .local name does.
    kept_cfg = etc/"xymon/xymonserver.cfg"
    kept_name = kept_cfg.read[/^XYMONSERVERHOSTNAME="([^"]+)"/, 1] if kept_cfg.file?
    ENV["XYMONHOSTNAME"]     = kept_name || Utils.safe_popen_read("uname", "-n").chomp
    ENV["XYMONHOSTIP"]       = "127.0.0.1"
    ENV["MANROOT"]           = man.to_s

    # Redirect stdin from /dev/null so any remaining probe prompt gets EOF and
    # falls back to its default instead of blocking a non-interactive build.
    system "/bin/sh", "-c", "exec ./configure --server </dev/null"
    system "make"
    # The install targets cp into $XYMONHOME/{bin,etc,...} without creating them;
    # Homebrew only makes `prefix`, so pre-create the layout.
    %w[bin etc ext web cgi-bin cgi-secure www server download].each { |d| (prefix/d).mkpath }
    # INSTALLROOT unset → install directly into XYMONTOPDIR (= prefix).
    system "make", "install", "PKGBUILD=1"
    # Opt-in in 4.3.31: the five diagnostic programs the build makes and
    # a plain install discards (xymonloadhosts, xymonstackio,
    # xymonavailability, xymonlocator, xymonnetprobe), into server/bin
    # beside the rest, and their one manual page, xymontools(1). xymon-rpm
    # ships them as xymon-tools. Server builds only, which this is.
    system "make", "install-tools", "PKGBUILD=1"
    # The port in the address Xymon gives its own pages: the links in an
    # alert, the graphs a CGI or a tool fetches. Xymon ships XYMONWEBHOST
    # without one, which is port 80, while the web server the caveats set
    # up, Homebrew's Apache, listens on 8080: every such address was refused.
    # In the shipped file, before persist_etc: an xymonserver.cfg the admin
    # edited is kept, and the caveats tell them. inreplace fails the build
    # if the line is no longer as Xymon ships it today.
    inreplace prefix/"server/etc/xymonserver.cfg",
              'XYMONWEBHOST="http://$XYMONSERVERWWWNAME"',
              'XYMONWEBHOST="http://$XYMONSERVERWWWNAME:8080"'
    # `configure --server` lays the server out under prefix/server/, and a
    # client of its own under prefix/client/. That client goes: the link to
    # xymon-client takes its place, so tasks.cfg's [xymonclient] task, whose
    # paths are @XYMONTOPDIR@/client/..., runs xymon-client, with its
    # configuration, etc/xymon-client, and its state, var/xymon-client.
    rm_r prefix/"client"
    ln_s Formula["xymon-client"].opt_prefix, prefix/"client"
    # Ensure the skip_clean'd runtime dirs exist in the staged keg (make
    # install does not reliably create the empty ones).
    (prefix/"server/tmp").mkpath
    %w[html notes rep snap wml].each { |d| (prefix/"server/www"/d).mkpath }

    # Log rotation: nothing else does it, and launchd's .out/.err and the
    # Xymon logs grow without limit. lib/xymon-rotatelogs (copy, gzip,
    # truncate, keep five) goes beside the programs, and a task in tasks.d
    # runs it once a day over XYMONSERVERLOGS, where xymonserver.cfg sends
    # every server log, its client task's included. In the keg's etc
    # before persist_etc, so it is the admin's to edit: the size, the
    # count, the directories, or DISABLED. The script says why not newsyslog.
    cp Pathname(__FILE__).dirname.parent/"lib/xymon-rotatelogs", prefix/"server/bin/xymon-rotatelogs"
    chmod 0755, prefix/"server/bin/xymon-rotatelogs"
    (prefix/"server/etc/tasks.d/rotatelogs.cfg").write <<~EOS
      # Rotates the logs once a day: see xymon-rotatelogs for what it keeps.
      # Change the size (-s BYTES), the count (-k N) or the directories here,
      # or add a DISABLED line to stop it.
      [rotatelogs]
      	ENVFILE #{prefix}/server/etc/xymonserver.cfg
      	CMD xymon-rotatelogs $XYMONSERVERLOGS
      	LOGFILE $XYMONSERVERLOGS/rotatelogs.log
      	INTERVAL 1d
    EOS

    # Persist config in #{etc}/xymon so edits (hosts.cfg, graphs.cfg,
    # alerts.cfg, xymonserver.cfg ...) survive reinstalls and upgrades;
    # see lib/xymon_etc.rb for how (shared with xymon-client).
    # Required here, not at the top of the file: postinstall re-loads the
    # formula from the keg's .brew copy, where the tap's lib/ is absent.
    require_relative "../lib/xymon_etc"
    XymonEtc.persist_etc(self, prefix/"server/etc", etc/"xymon")

    # The state, out of the keg and into the var tree, each keg path a
    # symlink to its place there: see keep_in_var in lib/xymon_etc.rb for
    # how, and for why here and not in post_install.
    # XYMONLOGDIR and the launchd service's logs, and XYMONRUNDIR where
    # xymonserver.cfg has one: nothing else creates them, and without the
    # second xymond runs with no pidfile ("Cannot open PID file").
    (var/"log/xymon").mkpath
    (var/"run/xymon").mkpath
    # XYMONVAR -- RRDs, history, acks, disabled flags, status logs -- bakes
    # as prefix/data: inside the keg, a reinstall would wipe all of it.
    xymonvar = var/"xymon"
    %w[rrd acks data disabled hist histlogs hostdata logs].each { |d| (xymonvar/d).mkpath }
    XymonEtc.keep_in_var(prefix/"data", xymonvar)
    # XYMONTMP holds xymond's checkpoint: inside the keg, every install
    # discards the whole status board, with the flap history and the live
    # acknowledgements, and the web UI is blank until a client reports.
    xymontmp = var/"xymon/tmp"
    XymonEtc.keep_in_var(prefix/"server/tmp", xymontmp)
    # ext holds what xymonlaunch starts from tasks.cfg and tasks.d --
    # xymonnet-again.sh, and every extension the admin installs there, as
    # xymon-plugins does: inside the keg, every upgrade took them away,
    # leaving links in tasks.d that xymonlaunch skips without a word. What
    # this keg ships there is Xymon's code, like bin/, and replaces the copy
    # in the var tree; everything else there is the admin's and is kept.
    XymonEtc.keep_in_var(prefix/"server/ext", xymonvar/"ext", replace: true)
    # The generated reports: www/rep (report.cgi), www/snap (snapshot.cgi)
    # and www/periodic (xymonreports.sh, the periodic-* tasks) are written
    # under XYMONWWWDIR, and inside the keg every install threw them away.
    # And what is kept under it for good: www/notes, the notes an admin
    # writes for a host, by hand or through the storenotes task, and
    # www/html, where the storestatus task keeps each status as a page.
    # Inside the keg, every install emptied them. What is written again
    # every run stays there: xymongen's pages, and www/wml, its WAP cards,
    # which Xymon drops after 4.3.31; and so do Xymon's own gifs, help and
    # menu.
    %w[rep snap periodic notes html].each do |d|
      XymonEtc.keep_in_var(prefix/"server/www"/d, xymonvar/"www"/d)
    end

    # Each name in cgi-bin/cgi-secure is a hard link to server/bin/cgiwrap.
    # install-cgi was not ordered after install-bin, so a parallel make
    # could start linking before cgiwrap had been copied: the first names
    # failed for want of the source, the rest succeeded once it appeared,
    # and the loop reported success either way. history.sh and eventlog.sh
    # - the first two - were missing from a keg and their pages 404'd.
    # Ordered and made fatal upstream; this stays for the releases before
    # that, 4.3.31 among them.
    cgiwrap = prefix/"server/bin/cgiwrap"
    if cgiwrap.exist?
      {
        prefix/"cgi-bin"    => %w[history.sh eventlog.sh report.sh reportlog.sh snapshot.sh
                                  findhost.sh csvinfo.sh columndoc.sh datepage.sh svcstatus.sh
                                  historylog.sh confreport.sh confreport-critical.sh
                                  criticalview.sh certreport.sh nongreen.sh hostgraphs.sh
                                  ghostlist.sh notifications.sh acknowledgements.sh hostlist.sh
                                  topchanges.sh appfeed.sh appfeed-critical.sh showgraph.sh
                                  perfdata.sh],
        prefix/"cgi-secure" => %w[acknowledge.sh enadis.sh criticaleditor.sh ackinfo.sh
                                  useradm.sh chpasswd.sh],
      }.each do |dir, names|
        dir.mkpath
        names.each { |n| File.link(cgiwrap, dir/n) unless (dir/n).exist? }
      end
    end
  end

  # No service block: the one service of a Mac is xymon-client's. Its
  # xymonlaunch-run finds this formula's opt link and runs
  # server/bin/xymonlaunch --no-daemon with server/etc/tasks.cfg and
  # xymonserver.cfg, in the foreground, so launchd supervises it. With a
  # service here as well, a server could run both and report twice.

  def caveats
    preview_left_caveat(etc/"xymon", var/"xymon", <<~WHAT) + <<~EOS
      - hosts.cfg, alerts.cfg, analysis.cfg and the other files you edited,
        and what you put in the *.d directories, xymonserver.d among them;
      - xymonpasswd and xymongroups, the web users: without xymonpasswd the
        secure pages fail, and an extension that takes its users from it
        has none;
      - your extensions and what they keep: ext/ under the data directory,
        and their own files and tokens beside it.
    WHAT
      Xymon server installed under #{opt_prefix}/server.
      Build-only: it does NOT create a xymon user or web-server config. Edit the
      monitored-host list (#{opt_prefix}/server/etc/hosts.cfg) and runtime paths, then:
        brew services start xymon-client
      or, where the client's service runs already:
        brew services restart xymon-client

      That is the one Xymon service of a Mac, the client formula's: while this
      formula is installed it runs the server, and this formula has no service
      of its own, so a server cannot report twice.
      - Upgrading from a revision that had a service of its own: stop it, then
        start the one service.
          brew services stop xymon-server
          brew services start xymon-client
        Until the old one is stopped, the new one cannot run: port 1984 is taken.

      Config lives in #{etc}/xymon (the keg's server/etc is a symlink to it),
      so your edits survive reinstalls and upgrades. A file you never edited
      is replaced by the new upstream one; a file you edited keeps your version,
      with the new upstream one written alongside as *.default.

      This host is monitored by xymon-client, which this formula requires:
      the server runs it from tasks.cfg, with its configuration in
      #{etc}/xymon-client.
      - Before Xymon 4.3.32, the server's client takes XYMSRV from
        #{etc}/xymon-client/xymonclient.cfg: if it names another server,
        this host's data goes there. Set it to 127.0.0.1.
      - To turn this server back into a client, keep the client first, and
        restart the service, which then runs the client alone:
          brew install xymon-client
          brew uninstall xymon-server
          brew services restart xymon-client
        A plain `brew uninstall xymon-server` also removes the client,
        installed as its dependency.
      - Upgrading from a revision that bundled its own client: its config,
        #{etc}/xymon/client, is no longer read. Carry what you changed there
        over to #{etc}/xymon-client, then delete it and #{var}/xymon/client.

      The server extensions, server/ext, are a symlink into #{var}/xymon/ext:
      what you install there survives upgrades too.
      From Xymon 4.3.32, pidfiles and sockets are in #{var}/run/xymon
      (XYMONRUNDIR in xymonserver.cfg), no longer among the logs: what reads
      a socket there by its path, as an extension's client does, needs the
      new one after the upgrade that moves it.

      Binaries are under #{opt_prefix}/server/bin (not linked into PATH); run e.g.
        #{opt_prefix}/server/bin/xymon 127.0.0.1 "ping"

      After a `brew reinstall`/upgrade, restart the service:
        brew services restart xymon-client
      CGIs are served from the versioned keg, so a running web server keeps
      using the old path until reloaded: reload it too. For Homebrew's Apache,
      as the user that started it:
        #{HOMEBREW_PREFIX}/bin/httpd -k graceful

      Web UI: Xymon's pages are static HTML + CGIs that need an HTTP server with
      CGI - the formula does NOT touch your web server (that's an admin choice).
      The install wrote a ready-to-include Apache config (real paths baked in) at
        #{opt_prefix}/server/etc/xymon-apache.conf
      To serve it with Homebrew Apache:
        brew install httpd
        echo 'Include #{opt_prefix}/server/etc/xymon-apache.conf' | sudo tee -a #{HOMEBREW_PREFIX}/etc/httpd/httpd.conf
        # Homebrew's Apache ships these modules disabled; the cgi/cgid LoadModule
        # lines are indented inside <IfModule> MPM guards, so match leading space
        # and uncomment both (the guard loads only the one matching your MPM):
        sudo sed -i '' -E 's@^([[:space:]]*)#(LoadModule (rewrite|alias|cgid|cgi|authz_core|include)_module)@\\1\\2@' #{HOMEBREW_PREFIX}/etc/httpd/httpd.conf
        #{HOMEBREW_PREFIX}/bin/httpd -t          # expect: Syntax OK
        brew services start httpd
      then open  http://localhost:8080/xymon/
      (8080 is Homebrew Apache's default; port 80 is privileged - to use it,
       set 'Listen 80' in httpd.conf and run 'sudo brew services start httpd'.)
      A new install names the server as this Mac is named (uname -n): in
      xymonserver.cfg, XYMONSERVERHOSTNAME, the host it monitors itself as,
      listed under that name in hosts.cfg, and XYMONSERVERWWWNAME, the name
      in the links of an alert. Later installs keep the name that is there.
      - An install from before this is named "localhost", and its alert
        links open on this Mac alone: set XYMONSERVERWWWNAME to the name or
        address other machines reach this Mac by, then restart the service.
      Xymon builds the address of its own pages, for the links in an alert
      and the graphs, from XYMONWEBHOST in xymonserver.cfg, which this
      formula ships with that port:
        XYMONWEBHOST="http://$XYMONSERVERWWWNAME:8080"
      - Serving Xymon on another port, or on 80: change or drop the ":8080"
        there, then restart the service.
      - An xymonserver.cfg you edited is kept as it was: if its XYMONWEBHOST
        has no port and your web server listens on 8080, add ":8080".

      The secure pages (acknowledge, enable/disable, the critical-systems editor,
      user admin, password change) sit behind HTTP authentication against
        #{etc}/xymon/xymonpasswd
      which nothing creates: until it exists, every /xymon-seccgi/ request fails
      with a 500. Create it with the first user. It has to belong to the user
      the web server runs as, which reads it and, for the user admin and
      password pages, rewrites it. Homebrew's Apache started as above, with
      `brew services start httpd`, runs as you, so the file you create is right:
        htpasswd -c -B #{etc}/xymon/xymonpasswd admin
        chmod 600 #{etc}/xymon/xymonpasswd
      Started with sudo, for port 80, it runs as _www: then hand the file over.
        sudo chown _www #{etc}/xymon/xymonpasswd
      More users: the user admin page, or `htpasswd -B` as that user.
      Those two pages run htpasswd from xymonserver.cfg's PATH, which has no
      #{HOMEBREW_PREFIX}/bin: add it there for them. xymongroups is needed only
      if you uncomment AuthGroupFile in xymon-apache.conf.

      xymond needs one SysV shared-memory segment per channel (~9-10 per
      process); macOS's default kern.sysv.shmseg=8 is too low, and xymond
      crash-loops with "Could not attach shm / Too many open files" until it
      is raised. Check with `sysctl kern.sysv.shmseg`; to raise the limits,
      run this (root), then reboot so they take before shm is first used:

        sudo sh -c 'f=/etc/sysctl.conf; t=$(mktemp); { grep -v "^kern.sysv.shm" "$f" 2>/dev/null; printf "%s\\n" kern.sysv.shmmax=67108864 kern.sysv.shmmni=128 kern.sysv.shmseg=64 kern.sysv.shmall=32768; } > "$t" && mv "$t" "$f"' && sudo reboot

      The netstat graph shows no TCP data on macOS until a kernel setting is
      changed: net.inet.tcp.disable_access_to_stats=1, the default, makes
      netstat -s report every TCP counter as 0 (UDP is unaffected). To get the
      counters, run this (root); the second line keeps it across reboots:

        sudo sysctl net.inet.tcp.disable_access_to_stats=0
        echo net.inet.tcp.disable_access_to_stats=0 | sudo tee -a /etc/sysctl.conf
    EOS
  end

  # What a preview formula left behind, for the caveats, or nothing. The
  # previews keep directories of their own, named as this formula's with
  # "-preview" added, so that one cannot damage a production install; the
  # other side of that is that moving from a preview to this formula starts
  # from fresh directories, and without a word the web users, the hosts and
  # every local setting stay where they were. Nothing is copied for the
  # admin: the files there name the preview's paths, and monitoring data
  # cannot be merged into an install that has its own. In a preview
  # formula, generated from this one, the names looked for end in
  # "-preview-preview" and never exist.
  def preview_left_caveat(own_etc, own_var, what)
    left = [own_etc, own_var].map { |d| Pathname.new("#{d}-preview") }.select(&:directory?)
    return "" if left.empty?

    <<~EOS
      A preview formula was installed here before. What was set up under it
      is still in its directories, which this formula does not read:
        #{left.join("\n  ")}
      Nothing was copied. What to carry over by hand, with the service
      stopped, into #{own_etc} and #{own_var}:
      #{what.chomp}
      A file copied whole still names the preview's paths ("-preview"): put
      your changes into the new file, or correct the paths. The monitoring
      data is not in this list: it is not safe to merge into an install that
      has its own. Once nothing there is needed, delete those directories,
      and this notice goes.

    EOS
  end

  test do
    assert_predicate prefix/"server/bin/xymond", :exist?
    # server/etc must BE a symlink into #{etc}/xymon (made at install time):
    # an existence check alone would also pass on a real, unwired etc/ dir.
    assert_predicate prefix/"server/etc", :symlink?
    # XYMONTMP must live outside the keg, or every install throws away
    # xymond's checkpoint and the web UI is blank until a client reports.
    assert_predicate prefix/"server/tmp", :symlink?
    # And the server extensions, or every upgrade throws them away; Xymon's
    # own is there through the link.
    assert_predicate prefix/"server/ext", :symlink?
    assert_predicate prefix/"server/ext/xymonnet-again.sh", :file?
    # So must the generated reports and the host notes, or every install
    # throws them away.
    %w[rep snap periodic notes html].each do |d|
      assert_predicate prefix/"server/www"/d, :symlink?
      assert_predicate prefix/"server/www"/d, :directory?
    end
    assert_predicate prefix/"server/etc/xymonserver.cfg", :exist?
    # xymonnet was built with an LDAP library: it names it only then.
    assert_match "LDAP library", shell_output("#{prefix}/server/bin/xymonnet --version")
    # The runtime directory: made at install, and the one this
    # install's xymonserver.cfg names where the build has the setting
    # (4.3.31 has none). Read from the copy of what was shipped, since a
    # file the admin edited is kept.
    assert_predicate var/"run/xymon", :directory?
    shipped = (etc/"xymon/.shipped/xymonserver.cfg").read
    assert_includes shipped, "XYMONRUNDIR=\"#{var}/run/xymon\"" if shipped.include?("XYMONRUNDIR=")
    # The address of Xymon's own pages carries the port of the web server
    # the caveats set up.
    assert_includes shipped, 'XYMONWEBHOST="http://$XYMONSERVERWWWNAME:8080"'
    # One name for the server, the host hosts.cfg ships: under two, its own
    # client reports for a host xymond does not know.
    name = shipped[/^XYMONSERVERHOSTNAME="([^"]+)"/, 1]
    refute_nil name
    assert_includes shipped, "XYMONSERVERWWWNAME=\"#{name}\""
    assert_match(/^127\.0\.0\.1\s+#{Regexp.escape(name)}\s/, (etc/"xymon/.shipped/hosts.cfg").read)
    # The cgiwrap hard links a parallel make was observed dropping. The
    # install restores any that are missing, so these must be there after
    # an upgrade as well as a fresh install.
    assert_predicate prefix/"cgi-bin/history.sh", :exist?
    assert_predicate prefix/"cgi-bin/eventlog.sh", :exist?
    assert_predicate prefix/"cgi-secure/useradm.sh", :exist?
    # The server's client is xymon-client, through the link tasks.cfg's
    # [xymonclient] task goes by: what it runs and the configuration it
    # reads are the client formula's. xymon-client's own test covers the rest.
    assert_predicate prefix/"client", :symlink?
    assert_equal Formula["xymon-client"].opt_prefix.realpath, (prefix/"client").realpath
    assert_predicate prefix/"client/bin/xymonclient.sh", :executable?
    assert_predicate prefix/"client/etc/xymonclient.cfg", :file?
    assert_match "#{opt_prefix}/client/bin/xymonclient.sh", (prefix/"server/etc/tasks.cfg").read
    # Log rotation: the task is there, and the script rotates a log past
    # the size, keeps a copy, and leaves a small one alone.
    assert_predicate prefix/"server/etc/tasks.d/rotatelogs.cfg", :file?
    logs = testpath/"logs"
    logs.mkpath
    (logs/"big.log").write("x" * 2_000_000)
    (logs/"small.log").write("y")
    system prefix/"server/bin/xymon-rotatelogs", "-s", "1000000", logs
    assert_predicate logs/"big.log.1.gz", :file?
    assert_equal 0, (logs/"big.log").size
    assert_equal 1, (logs/"small.log").size
    # The diagnostic programs install-tools adds, and their manual page.
    %w[xymonloadhosts xymonstackio xymonavailability xymonlocator xymonnetprobe].each do |t|
      assert_predicate prefix/"server/bin"/t, :executable?
    end
    assert_predicate man1/"xymontools.1", :exist?
    # One of them runs: without arguments xymonloadhosts prints its usage.
    assert_match "Usage:", shell_output("#{prefix}/server/bin/xymonloadhosts 2>&1", 1)
    # What a preview left is named in the caveats while its directory is
    # there, with what to carry over, and not otherwise.
    own = testpath/"own"
    assert_empty preview_left_caveat(own/"etc", own/"var", "- this\n")
    (testpath/"own/var-preview").mkpath
    left = preview_left_caveat(own/"etc", own/"var", "- this\n")
    assert_match "does not read:\n  #{own}/var-preview\nNothing was copied.", left
    assert_match "into #{own}/etc and #{own}/var:\n- this\nA file copied whole", left
    refute_match "#{own}/etc-preview", left
  end
end
