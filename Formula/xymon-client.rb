class XymonClient < Formula
  desc "Xymon network and systems monitor (client only)"
  homepage "https://xymon.com/"
  license "GPL-2.0-or-later"

  # The latest stable release; --HEAD builds the current main instead.
  url "https://github.com/xymon-monitoring/xymon/releases/download/rel-4.3.31/xymon-4.3.31.tar.gz"
  sha256 "09f297cf261634529b03b37a03816a9b501dc3757da2c9094e3791bfa544fa18"
  head "https://github.com/xymon-monitoring/xymon.git", branch: "main"
  # 1: the one service of a Mac, started through xymonlaunch-run.
  revision 1

  # Local analysis is a client-only choice: the client judges cpu, disk,
  # memory and the rest itself, against its own localclient.cfg, and sends
  # the results; the server's analysis.cfg then does not apply to it. Off by
  # default (below); it needs pcre2 for xymond_client.
  option "with-local-analysis", "Analyse the thresholds on this Mac, against its own localclient.cfg, instead of on the server"

  depends_on "openssl@3"
  depends_on "pcre2" if build.with? "local-analysis"

  # The server formula requires this one: on a server it is the server's own
  # client, run from tasks.cfg, and this formula's service runs the server.
  conflicts_with "xymon-server-preview", "xymon-server-preview@4.3.32",
                 "xymon-server-preview@4.3.34", "xymon-client-preview",
                 "xymon-client-preview@4.3.32", "xymon-client-preview@4.3.34",
                 because: "they install the same tools and run the same services"

  # ext/, logs/ and tmp/ ship empty; keep Homebrew's Cleaner from pruning them
  # so the keg has the paths post_install redirects out of it (below).
  #   tmp  -- xymonclient.sh assembles each report in tmp/msg.<hostname>.txt;
  #     missing, every collection cycle fails and nothing is ever sent.
  #   logs -- clientlaunch.cfg tasks write their LOGFILEs here.
  #   ext  -- drop-in dir for user hook scripts started from clientlaunch.cfg.
  skip_clean "ext", "logs", "tmp"

  def install
    # configure.client is env-var driven too. CONFTYPE picks where the
    # client's data is analysed: "server" sends the raw report and the
    # server's analysis.cfg sets the thresholds, Xymon's usual setup and
    # what xymon-rpm's xymon-client does; "client" builds the local client
    # (clientlaunch.cfg runs xymonclient.sh --local, xymond_client is built
    # and installed). The formula used to build "client" always, so the
    # server's thresholds never applied to a Mac; it is the option now.
    # Decided in #28 (item 2). XYMSRV is the server this client reports to
    # (set at runtime).
    ENV["CONFTYPE"]      = build.with?("local-analysis") ? "client" : "server"
    ENV["XYMONUSER"]     = ENV["USER"]
    ENV["XYMONTOPDIR"]   = prefix.to_s
    ENV["XYMONHOSTNAME"] = "localhost"
    ENV["XYMONHOSTIP"]   = "127.0.0.1"
    ENV["XYMSRV"]        = "127.0.0.1"

    # Redirect stdin from /dev/null (same guard as the server build) so any
    # stray prompt gets EOF and falls back to its default instead of
    # blocking a non-interactive build until the CI timeout.
    system "/bin/sh", "-c", "exec ./configure --client </dev/null"
    system "make"
    # The client install targets cp into $XYMONHOME/{bin,etc,...} without
    # creating them first; Homebrew only makes `prefix`, so pre-create them.
    %w[bin etc ext local logs tmp].each { |d| (prefix/d).mkpath }
    system "make", "install", "PKGBUILD=1"
    # Over the built clientupdate. In server mode, when the server's
    # client-local.cfg sets clientversion: for this host, xymonclient.sh
    # execs `clientupdate --update=VERSION --reexec`, which fetches a
    # tarball from the server and unpacks it over XYMONHOME: this keg. A
    # Homebrew install is updated with brew, so the stand-in declines; the
    # same one as xymon-server's, see there for why not just removing it.
    (prefix/"bin/clientupdate").unlink
    (prefix/"bin/clientupdate").write <<~SH
      #!/bin/sh
      # Stands in for Xymon's clientupdate: a Homebrew install is updated with
      # brew, not by a tarball its server pushes.
      case "${1:-}" in
      --level)
      	exit 0
      	;;
      --update=*)
      	echo "clientupdate: not updating to ${1#--update=}: installed with Homebrew; run brew upgrade" >&2
      	exit 0
      	;;
      *)
      	echo "usage: clientupdate --level | --update=VERSION" >&2
      	exit 2
      	;;
      esac
    SH
    chmod 0755, prefix/"bin/clientupdate"
    # The drop-in directories the two config files declare ("optional
    # directory .../etc/clientlaunch.d" and ".../etc/xymonclient.d"), which
    # 4.3.31's client/Makefile does not create; a missing one is skipped
    # silently, so nothing says why a drop-in was never read. With them, a
    # local task or setting is a file of the admin's own and the shipped
    # files keep following upstream. Before persist_etc, which mirrors
    # directories into #{etc}/xymon-client. Upstream creates them from
    # xymon#411 on; this stays until the pinned release carries it.
    %w[clientlaunch.d xymonclient.d].each { |d| (prefix/"etc"/d).mkpath }

    # Log rotation, as in xymon-server.rb: the script beside the programs,
    # and a task in clientlaunch.d that runs it once a day over the tasks'
    # logs and the launchd service's. The client's PATH has no bin, so the
    # full path. In the keg's etc before persist_etc, so it is the admin's.
    cp Pathname(__FILE__).dirname.parent/"lib/xymon-rotatelogs", prefix/"bin/xymon-rotatelogs"
    chmod 0755, prefix/"bin/xymon-rotatelogs"
    # The service's program: it runs the server where the server formula is
    # installed and this client otherwise. The script says how it chooses.
    cp Pathname(__FILE__).dirname.parent/"lib/xymonlaunch-run", prefix/"bin/xymonlaunch-run"
    chmod 0755, prefix/"bin/xymonlaunch-run"
    (prefix/"etc/clientlaunch.d/rotatelogs.cfg").write <<~EOS
      # Rotates the logs once a day: see xymon-rotatelogs for what it keeps.
      # Change the size (-s BYTES), the count (-k N) or the directories here,
      # or add a DISABLED line to stop it.
      [rotatelogs]
      	ENVFILE $XYMONCLIENTHOME/etc/xymonclient.cfg
      	CMD $XYMONCLIENTHOME/bin/xymon-rotatelogs $XYMONCLIENTLOGS #{var}/log/xymon/
      	LOGFILE $XYMONCLIENTLOGS/rotatelogs.log
      	INTERVAL 1d
    EOS

    # Persist config in #{etc}/xymon-client so edits (XYMSRV in
    # xymonclient.cfg, clientlaunch.cfg tasks ...) survive reinstalls and
    # upgrades; see lib/xymon_etc.rb for how (shared with xymon-server).
    # Required here, not at the top of the file: postinstall re-loads the
    # formula from the keg's .brew copy, where the tap's lib/ is absent.
    require_relative "../lib/xymon_etc"
    XymonEtc.persist_etc(self, prefix/"etc", etc/"xymon-client")
  end

  # The client's state lives in #{var}/xymon-client, not in the keg: a
  # reinstall or a version bump replaces the keg, and would otherwise empty
  #   ext    -- the admin's hook scripts, started from clientlaunch.cfg;
  #   local  -- the admin's local additions;
  #   logs   -- the tasks' logs, where the last failure is;
  #   tmp    -- the last report and logfetch's position in each watched file.
  # Each keg path becomes a symlink into the var tree, as the server formula
  # does for its tmp and reports. Contents still inside a keg -- this one
  # after `brew postinstall`, or the previous version's, which an upgrade
  # removes only after this step -- move over first, so the first install
  # with this formula keeps what the one before it made, and a file that is
  # there already is kept rather than overwritten.
  def post_install
    state = var/"xymon-client"
    %w[ext local logs tmp].each do |d|
      keep = state/d
      keep.mkpath
      indir = prefix/d
      prefix.parent.children.map { |keg| keg/d }.each do |old|
        next unless old.directory? && !old.symlink?

        old.children.each { |c| mv c, keep/c.basename unless (keep/c.basename).exist? }
      end
      rm_rf indir
      ln_sf keep, indir
    end
    # The launchd service logs to #{var}/log/xymon; nothing else creates that
    # dir on a client-only machine, and launchd will not create missing log
    # directories itself.
    (var/"log/xymon").mkpath
  end

  # The one Xymon service of a Mac: `brew services start xymon-client`,
  # whichever role it has. launchd runs xymonlaunch-run, which runs the
  # server's xymonlaunch while the server formula is installed (its opt link
  # is the marker) and this client's otherwise, in the foreground, so launchd
  # supervises xymonlaunch itself. The server formula has no service of its
  # own: with one service a server cannot report twice, as xymon-rpm's one
  # unit. xymonlaunch-run says how each role is started, and why the client
  # one first waits for its server.
  service do
    run [opt_prefix/"bin/xymonlaunch-run", opt_prefix,
         HOMEBREW_PREFIX/"opt/xymon-server", var/"log/xymon"]
    keep_alive true
    working_dir opt_prefix
    log_path "#{var}/log/xymon/xymonlaunch.out"
    error_log_path "#{var}/log/xymon/xymonlaunch.err"
  end

  def caveats
    preview_left_caveat(etc/"xymon-client", var/"xymon-client", <<~WHAT) + <<~EOS
      - XYMSRV and what else you set in xymonclient.cfg, and localclient.cfg
        if you edited it;
      - what you put in clientlaunch.d and xymonclient.d;
      - your scripts in ext/ and local/ under the data directory.
    WHAT
      Xymon client installed under #{opt_prefix}.
      Set XYMSRV (the server address) in #{etc}/xymon-client/xymonclient.cfg, then:
        brew services start xymon-client

      This is the one Xymon service of a Mac. Where xymon-server is installed
      too, it runs the server, which runs this client from tasks.cfg; the server
      formula has no service of its own. After installing or uninstalling
      xymon-server, restart it, and it takes the other role:
        brew services restart xymon-client

      As a client, the service first waits until XYMSRV answers, so the report
      after a boot is not lost, and starts anyway after 90 seconds. Another
      limit, or 0 for no wait: XYMONCLIENT_WAIT="N" in xymonclient.cfg.

      Config lives in #{etc}/xymon-client (the keg's etc/ is a symlink to it),
      so your edits survive reinstalls and upgrades. A file you never edited
      is replaced by the new upstream one; a file you edited keeps your version,
      with the new upstream one written alongside as *.default. The client's
      state does too: ext/, local/, logs/ and tmp/ are symlinks into
      #{var}/xymon-client, so hook scripts, local additions, the tasks' logs
      and logfetch's positions outlive the keg.

      After a `brew reinstall`/upgrade, restart the service (the running
      xymonlaunch still points into the replaced keg):
        brew services restart xymon-client

      Upgrading from a revision that kept config inside the keg? Those edits
      were not migrated - re-set XYMSRV in #{etc}/xymon-client/xymonclient.cfg.

      The client sends its raw data and the server's analysis.cfg sets the
      thresholds (cpu, disk, memory, procs ...), unless installed
      --with-local-analysis, which has the Mac judge them itself against its
      own #{etc}/xymon-client/localclient.cfg. Earlier revisions of this
      formula always did the latter: a clientlaunch.cfg you never edited is
      replaced and switches over; one you edited keeps "--local" on the
      [client] task, which then fails for want of xymond_client. To keep local
      analysis, reinstall --with-local-analysis.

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
    # A client-only build lays out under the prefix root (bin/, etc/, ...);
    # prefix/client only exists in the *server* layout.
    assert_predicate prefix/"bin/xymonlaunch", :exist?
    # The service's program. With a server formula's directory there but no
    # server in it, it refuses rather than run the client in its place.
    assert_predicate prefix/"bin/xymonlaunch-run", :executable?
    (testpath/"server-top").mkpath
    out = shell_output("#{prefix}/bin/xymonlaunch-run #{opt_prefix} #{testpath}/server-top #{testpath} 2>&1", 1)
    assert_match "server role selected but", out
    # etc/ must BE a symlink into #{etc}/xymon-client (made at install time):
    # an existence check alone would also pass on a real, unwired etc/ dir.
    assert_predicate prefix/"etc", :symlink?
    assert_predicate prefix/"etc/xymonclient.cfg", :exist?
    # The state must live outside the keg, or a reinstall throws away the
    # admin's hook scripts and logfetch's positions.
    %w[ext local logs tmp].each do |d|
      assert_predicate prefix/d, :symlink?
      assert_predicate prefix/d, :directory?
    end
    # The drop-in directories both config files include, so a local task
    # or setting does not have to be an edit of the shipped file.
    %w[clientlaunch.d xymonclient.d].each { |d| assert_predicate prefix/"etc"/d, :directory? }
    # Log rotation: the task is there, and the script rotates a log past
    # the size, keeps a copy, and leaves a small one alone.
    assert_predicate prefix/"etc/clientlaunch.d/rotatelogs.cfg", :file?
    logs = testpath/"logs"
    logs.mkpath
    (logs/"big.log").write("x" * 2_000_000)
    (logs/"small.log").write("y")
    system prefix/"bin/xymon-rotatelogs", "-s", "1000000", logs
    assert_predicate logs/"big.log.1.gz", :file?
    assert_equal 0, (logs/"big.log").size
    assert_equal 1, (logs/"small.log").size
    # Where the data is analysed: --local on the [client] task, and
    # xymond_client to run it, only with the option.
    if build.with? "local-analysis"
      assert_match(/--local/, (prefix/"etc/clientlaunch.cfg").read)
      assert_predicate prefix/"bin/xymond_client", :executable?
    else
      refute_match(/--local/, (prefix/"etc/clientlaunch.cfg").read)
      refute_predicate prefix/"bin/xymond_client", :exist?
    end
    # The clientupdate stand-in, not the built program: --level prints
    # nothing (xymonclient.sh then uses `xymon --version`), --update
    # declines without touching anything and exits 0, so the client run
    # that asked for it does not fail.
    cu = prefix/"bin/clientupdate"
    assert_equal "#!/bin/sh", File.open(cu, &:readline).chomp
    assert_equal "", shell_output("#{cu} --level")
    # In a directory of its own: brew seeds testpath with a .gitconfig.
    home = testpath/"home"
    home.mkpath
    cd home do
      out = shell_output("XYMONHOME=#{home} #{cu} --update=4.9.99 --reexec 2>&1")
      assert_match "not updating to 4.9.99", out
      assert_empty Dir.children(home)
    end
    # The client role's environment, as xymonlaunch-run builds it: xymoncmd
    # with the keg's opt --env path must set XYMONCLIENTHOME to the keg,
    # or the client tasks point at /etc and /bin and collect nothing. The
    # hostname and OS type come with it; xymonclient.sh needs both.
    env = shell_output("#{opt_prefix}/bin/xymoncmd --env=#{opt_prefix}/etc/xymonclient.cfg /usr/bin/env")
    assert_match "\nXYMONCLIENTHOME=#{opt_prefix}\n", "\n#{env}"
    assert_match(/^MACHINEDOTS=./, env)
    assert_match(/^SERVEROSTYPE=darwin$/, env)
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
