#!/bin/bash
#
# Does the client role of the one service collect and deliver? Its
# formula's test block checks the environment that role gets (#28, item 1);
# this runs the service's program, xymonlaunch-run, in the client role,
# against an installed xymon-server on the same machine, and reads the
# report back out of xymond. The server requires the client, so both are
# installed, and on such a Mac the service takes the server role: the
# client role is reached here by naming a server directory that is not
# there, as on a Mac without the server formula. That makes two
# xymonlaunch on one machine, which the one service never does; the
# server's own client reports under the server's name, `uname -n` on a new
# install (see live-server.sh), so the client role reports under a name of
# its own here, and the server's client does not touch the host this test
# reads.
#
# First, with no server running: a server directory with no server in it
# is refused, and the client role waits for its server and starts at the
# limit.
#
# The client role starts through xymoncmd, which reports under MACHINEDOTS
# where the environment has it and under `uname -n` otherwise; it is set
# here, to keep the two clients apart. That name is registered in the
# server's hosts.cfg first, as an administrator would, or xymond stores the
# report and analyses nothing, silently. The negative control reads the
# board for that host before the client runs.
#
# Usage: tests/live-client.sh SERVER_PREFIX CLIENT_PREFIX
#   the two kegs' opt prefixes (brew --prefix xymon-server, xymon-client).
# bash 3.2, as macOS ships it.

set -u

P=${1:?server prefix}
C=${2:?client prefix}
S=$P/server
host=xymon-live-client
log=${TMPDIR:-/tmp}/xymon-live.$$
mkdir -p "$log"
fail=0
. "$(dirname "$0")/lib.sh"

cleanup() {
	[ -n "${client_pid:-}" ] && kill "$client_pid" 2>/dev/null
	pkill -f "$C/" 2>/dev/null
	stop_server
	if [ "$fail" != 0 ]; then
		dump_logs "$log/clientlaunch.log" "$C/logs/xymonclient.log" \
			"$log/xymonlaunch.log" "$(brew --prefix)/var/log/xymon/xymond.log" \
			"$(brew --prefix)/var/log/xymon/clientdata.log"
	fi
	rm -rf "$log"
}
trap cleanup EXIT

need_shm

# The persisted hosts.cfg; the keg's server/etc is a symlink to it. No
# conn tag and noconn: xymonnet runs at the server's start, and a conn
# column for the host would land before the client has run.
hostscfg=$(brew --prefix)/etc/xymon/hosts.cfg
hostre=$(printf '%s' "$host" | sed 's/[.]/\\./g')
check "the client reports to this server: XYMSRV is 127.0.0.1" \
	"grep -q '^XYMSRV=\"127.0.0.1\"' $C/etc/xymonclient.cfg"
grep -qE "[[:space:]]$hostre([[:space:]]|\$)" "$hostscfg" 2>/dev/null ||
	echo "127.0.0.1 $host # noconn" >> "$hostscfg"
check "hosts.cfg names $host" "grep -qE '[[:space:]]$hostre([[:space:]]|\$)' $hostscfg"

echo "== the service's program picks its role =="
mkdir -p "$log/empty-top"
check "a server directory with no server in it is refused, not run as a client" \
	"! $C/bin/xymonlaunch-run $C $log/empty-top $log 2>$log/refused.err && grep -q 'server role selected but' $log/refused.err"
check "nothing listens on 1984 yet" "! $S/bin/xymon 127.0.0.1 ping"
XYMONCLIENT_WAIT=8 "$C/bin/xymonlaunch-run" "$C" "$log/no-server" "$log" 2>"$log/wait.err" &
client_pid=$!
sleep 3
check "the client role waits while its server does not answer" \
	"kill -0 $client_pid && ! pgrep -f '^$C/bin/xymonlaunch --no-daemon'"
check "and starts at the limit, saying so" \
	"wait_for 20 \"pgrep -f '^$C/bin/xymonlaunch --no-daemon'\" && grep -q 'did not answer in 8s; starting anyway' $log/wait.err"
kill "$client_pid" 2>/dev/null
wait_for 15 "! pgrep -f '$C/bin/'"
pkill -f "$C/" 2>/dev/null
client_pid=
# What that run assembled is not the report the checks below wait for.
rm -f "$C"/tmp/msg.*.txt "$log/clientlaunch.log"

start_server "$log"

# THE NEGATIVE CONTROL. If these columns exist before the client has run,
# every assertion below is meaningless.
board_before=$(board "$host" || true)
check "no client column for $host before the client runs (control)" \
	"! echo '$board_before' | grep -qE '\\|(cpu|disk|memory|procs)\\|'"

echo "== the client service collects and sends =="
check "nothing of the client runs before its service starts" \
	"! pgrep -f '$C/bin/xymonlaunch'"
# As xymon-client.rb's service block, with the keg's opt paths, but for the
# server directory, which is not there: the client role. Its server answers,
# so it does not wait.
MACHINEDOTS=$host "$C/bin/xymonlaunch-run" "$C" "$log/no-server" "$log" &
client_pid=$!
check "the client's xymonlaunch stayed in the foreground" "kill -0 $client_pid"
# clientlaunch.cfg runs the [client] task at start. Its report is a file in
# the keg's tmp before it is sent.
check "the client assembled a report" \
	"wait_for 60 'ls $C/tmp/msg.*.txt'"
check "the client found the programs it runs" \
	"! grep -q 'No such file' $log/clientlaunch.log $C/logs/xymonclient.log"
check "the server accepted a report for $host" \
	"wait_for 60 \"board $host | grep -q .\""
check "the server analysed it: cpu arrived for $host" \
	"wait_for 60 \"board $host | grep -q '^$host|cpu|'\""

echo "== and the data is real =="
b=$(board "$host" || true)
for col in cpu disk memory procs; do
	check "the $col status arrived for $host" "echo '$b' | grep -q '^$host|$col|'"
done
check "the statuses have a colour, not just a name" \
	"echo '$b' | grep -qE '\\|(green|yellow|red|clear)$'"
check "the client's xymonlaunch is still running" "kill -0 $client_pid"
check "the server's xymonlaunch is still running" "kill -0 $launch_pid"

if [ "$fail" = 0 ]; then echo "live client test passed"; else echo "live client test FAILED"; fi
exit "$fail"
