#!/bin/bash
#
# Does the installed server actually monitor? build.yml proves the formulae
# build, install and pass their test blocks, and would stay green if the
# daemons never spoke to each other: the standalone client's service never
# collected anything for months that way (#28, item 1). This starts the
# installed xymon-server the way the one launchd service does, through
# xymon-client's xymonlaunch-run, which must take the server role; waits for its
# client to report, and reads the result back out of xymond. That client is
# xymon-client, which tasks.cfg reaches through the server keg's client/
# link.
#
# The negative control comes first: the board is read before any client has
# reported and must carry no client column, so a query that always returns
# something cannot pass the rest.
#
# No launchd needed: xymonlaunch-run is started with the arguments the
# client formula's service block passes it and becomes xymonlaunch
# --no-daemon, in the foreground, which is also what makes the hostname
# below right. Started that way, the server's client
# reports under MACHINEDOTS as xymonserver.cfg has it, XYMONHOSTNAME at
# build time, the name shipped in hosts.cfg: the formula sets it to
# `uname -n` on a new install and to the name already there on a later one,
# so it is read from xymonserver.cfg here. Under a name hosts.cfg does not
# know, xymond would store the report and analyse nothing, silently: that
# is what xymon-rpm's first live run found. The name is asserted, not
# assumed: the board is read for it. XYMON_NEW_INSTALL=1, which CI sets,
# also requires the name to be this machine's.
#
# Usage: tests/live-server.sh [PREFIX [CLIENT_PREFIX]]
#   the two formulae's opt prefixes; they default to the installed kegs.
# bash 3.2, as macOS ships it. tests/live-client.sh is the standalone
# client's counterpart.

set -u

P=${1:-$(brew --prefix xymon-server)}
C=${2:-$(brew --prefix xymon-client)}
S=$P/server
host=$(sed -n 's/^XYMONSERVERHOSTNAME="\([^"]*\)".*/\1/p' "$S/etc/xymonserver.cfg")
log=${TMPDIR:-/tmp}/xymon-live.$$
mkdir -p "$log"
fail=0
. "$(dirname "$0")/lib.sh"

cleanup() {
	stop_server
	if [ "$fail" != 0 ]; then
		dump_logs "$log/xymonlaunch.log" "$(brew --prefix)/var/log/xymon/xymond.log" \
			"$(brew --prefix)/var/log/xymon/xymonclient.log"
	fi
	rm -rf "$log"
}
trap cleanup EXIT

echo "== the server has one name =="
check "xymonserver.cfg names the server (XYMONSERVERHOSTNAME is '$host')" "test -n '$host'"
if [ "${XYMON_NEW_INSTALL:-}" = 1 ]; then
	check "a new install names it as this machine, $(uname -n)" "test '$host' = '$(uname -n)'"
fi
check "hosts.cfg lists it" \
	"grep -qE '^127\\.0\\.0\\.1[[:space:]]+$(printf '%s' "$host" | sed 's/[.]/\\./g')[[:space:]]' $S/etc/hosts.cfg"

need_shm
start_server "$log"

# THE NEGATIVE CONTROL. If these columns exist before any client has run,
# every assertion below is meaningless. The whole board is not required to
# be empty: xymond reports its own column for this host at start.
board_before=$(board "$host" || true)
check "no client column for $host before the client reports (control)" \
	"! echo '$board_before' | grep -qE '\\|(cpu|disk|memory|procs)\\|'"

echo "== its client reports into it =="
# tasks.cfg runs the client at start and then every five minutes. The first
# report can lose the race with the analysis worker, so after a while the
# client is run once more by hand, as the task runs it: without --local and
# with MACHINEDOTS as the server's environment gives it.
if ! wait_for 90 "board $host | grep -q '|cpu|'"; then
	MACHINEDOTS=$host "$P/client/bin/xymoncmd" --env="$P/client/etc/xymonclient.cfg" \
		"$P/client/bin/xymonclient.sh" >"$log/client.log" 2>&1 || true
	check "the client found the programs it runs" "! grep -q 'No such file' $log/client.log"
	wait_for 30 "board $host | grep -q '|cpu|'" || true
fi

echo "== and the data is real =="
b=$(board "$host" || true)
for col in cpu disk memory procs; do
	check "the $col status arrived for $host" "echo '$b' | grep -q '^$host|$col|'"
done
check "the statuses have a colour, not just a name" \
	"echo '$b' | grep -qE '\\|(green|yellow|red|clear)$'"
check "xymonlaunch is still running" "kill -0 $launch_pid"

# The runtime directory, where this build's xymonserver.cfg has one (4.3.31
# has none, and keeps its pidfile among the logs): xymond's pidfile is
# there, and holds the pid of a running process.
rundir=$(sed -n 's/^XYMONRUNDIR="\([^"]*\)".*/\1/p' "$S/etc/xymonserver.cfg")
if [ -n "$rundir" ]; then
	echo "== pidfiles and sockets are in the runtime directory =="
	check "XYMONRUNDIR is $(brew --prefix)/var/run/xymon (is $rundir)" \
		"test '$rundir' = '$(brew --prefix)/var/run/xymon'"
	check "xymond's pidfile is in it, of a running process" \
		"kill -0 \$(cat '$rundir/xymond.pid')"
fi

# The address Xymon builds for its own pages, as its programs resolve it
# from this install's xymonserver.cfg: on the port of Homebrew's Apache,
# where the caveats have the pages served. Without the port it is port 80,
# and the links in an alert and the graph requests are refused. Read from
# the environment xymoncmd hands its command, not by naming the variable in
# the command: 4.3.31's xymoncmd expands a $NAME in its arguments before it
# reads the file, from the built-in defaults.
echo "== the address of its own pages =="
weburl=$("$S/bin/xymoncmd" --env="$S/etc/xymonserver.cfg" /usr/bin/env 2>/dev/null |
	sed -n 's/^XYMONWEBHOSTURL=//p')
check "XYMONWEBHOSTURL is http://$host:8080/xymon (is $weburl)" \
	"test '$weburl' = 'http://$host:8080/xymon'"

# Deliberately not asserted: conn. It comes from xymonnet through fping,
# which on macOS needs root for its ICMP socket, so it says what the
# runner's privileges are, not what the formula does. The web pages themselves:
# they need an HTTP server the formula leaves to the admin.

if [ "$fail" = 0 ]; then echo "live server test passed"; else echo "live server test FAILED"; fi
exit "$fail"
