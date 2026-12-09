# What XymonEtc.persist_etc leaves in #{etc} across an upgrade, for a file at
# the top level and for one in a drop-in directory.
#
#   brew ruby tests/persist-etc.rb
#
# `brew ruby`, not ruby: persist_etc installs through Homebrew's Pathname, and
# the *.default beside an edited file is Homebrew's doing (InstallRenamed),
# which this has to run for real. Nothing is built and no formula is loaded:
# two fake kegs are persisted into a scratch etc, one after the other, with an
# edit in between, as an install followed by an upgrade does.
#
# Xymon reads every file of a *.d directory, *.default included, so an edited
# drop-in must not get one beside it; at the top level it still must.

require "tmpdir"
require "install_renamed"
require_relative "../lib/xymon_etc"

FakeFormula = Struct.new(:prefix, :opt_prefix)

$failures = 0
def check(what, cond)
  puts "#{cond ? "ok      " : "NOT OK  "} #{what}"
  $failures += 1 unless cond
end

Dir.mktmpdir("xymon-persist-etc") do |tmp|
  tmp = Pathname.new(tmp)
  etc = (tmp/"etc/xymon").extend(InstallRenamed)

  # A keg's server/etc as `make install` leaves it, with VERSION in each file.
  keg = lambda do |version|
    prefix = tmp/"Cellar/xymon-server/#{version}"
    kegetc = prefix/"server/etc"
    (kegetc/"tasks.d").mkpath
    (kegetc/"hosts.d").mkpath
    (kegetc/"xymonserver.cfg").write "# shipped #{version}\n"
    (kegetc/"graphs.cfg").write "# shipped #{version}\n"
    (kegetc/"tasks.d/rotatelogs.cfg").write "[rotatelogs]\n\tCMD rotate-#{version}\n"
    (kegetc/"tasks.d/untouched.cfg").write "[untouched]\n\tCMD untouched-#{version}\n"
    XymonEtc.persist_etc(FakeFormula.new(prefix, tmp/"opt/xymon-server"), kegetc, etc)
    prefix
  end

  # --- install ---------------------------------------------------------------
  keg.call("1")
  check "an empty drop-in directory is created", (etc/"hosts.d").directory?
  check "a first install leaves no *.default", Dir[etc/"**/*.default"].empty?

  # --- the admin edits one file at the top level and one drop-in --------------
  (etc/"xymonserver.cfg").write "# edited by the admin\n"
  (etc/"tasks.d/rotatelogs.cfg").write "[rotatelogs]\n\tCMD the-admins-own\n"
  # What an earlier version of this helper left beside an edited drop-in.
  (etc/"tasks.d/rotatelogs.cfg.default").write "[rotatelogs]\n\tCMD left-by-an-earlier-install\n"

  # --- upgrade ---------------------------------------------------------------
  prefix = keg.call("2")

  check "the edited top-level file is kept",
        (etc/"xymonserver.cfg").read == "# edited by the admin\n"
  check "and the new version is beside it as *.default",
        (etc/"xymonserver.cfg.default").file? && (etc/"xymonserver.cfg.default").read.include?("shipped 2")
  check "an untouched top-level file is replaced",
        (etc/"graphs.cfg").read.include?("shipped 2") && !(etc/"graphs.cfg.default").exist?

  check "the edited drop-in is kept",
        (etc/"tasks.d/rotatelogs.cfg").read.include?("the-admins-own")
  check "no *.default is beside it, where Xymon would read it as a second definition",
        !(etc/"tasks.d/rotatelogs.cfg.default").exist?
  check "nothing but the two task files is in tasks.d",
        (etc/"tasks.d").children.map { |c| c.basename.to_s }.sort == %w[rotatelogs.cfg untouched.cfg]
  check "the new version of the edited drop-in is kept under .shipped",
        (etc/".shipped/tasks.d/rotatelogs.cfg").read.include?("rotate-2")
  check "an untouched drop-in is replaced",
        (etc/"tasks.d/untouched.cfg").read.include?("untouched-2")

  check "the keg's etc is a symlink to the persisted directory",
        (prefix/"server/etc").symlink? && (prefix/"server/etc").realpath == etc.realpath
end

puts
if $failures.zero?
  puts "persist-etc: all assertions passed"
else
  puts "persist-etc: #{$failures} assertion(s) failed"
  exit 1
end
