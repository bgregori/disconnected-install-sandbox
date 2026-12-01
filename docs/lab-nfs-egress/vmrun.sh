#!/bin/bash
# [VM=copy-vm] vmrun "<guest commands>" [wait-seconds]
# Runs commands in a copy VM (default copy-vm) over its serial console (as cloud-user, via the
# registry host) and prints the output between markers, ANSI codes stripped.
CMDS="$1"; WAIT="${2:-20}"; VM="${VM:-copy-vm}"
: "${LAB_CONSOLE_PASSWORD:?set LAB_CONSOLE_PASSWORD to the console password the test VM manifests were given (their CONSOLE_PASSWORD token)}"
ssh -q -o ConnectTimeout=15 -F ~/.ssh/config.d/disconnected-sandbox registry-sandbox "bash -s" <<REMOTE 2>&1 | grep -v -E '^(\*\*|You are|provided|device|-The|-At|-Comm|-This|-Notw|purposes|\(LE\)|communications|for any|to protect|or CI|by attorneys|Agreement|network operations|to routine)'
export KUBECONFIG=~/ocp-installer/auth/kubeconfig
pkill -f "virtctl console $VM " ; rm -f ~/console-$VM.log
( sleep 4; printf '\r'; sleep 2; printf 'cloud-user\r'; sleep 3; printf '%s\r' '${LAB_CONSOLE_PASSWORD}'; sleep 5
  printf '%s\r' "export TERM=dumb; echo ==BEGIN; $CMDS; echo ==END; exit"
  sleep $WAIT; printf '\035'; sleep 1 ) | script -qfc "virtctl console $VM -n copies" ~/console-$VM.log >/dev/null 2>&1 &
sleep \$(( 16 + $WAIT + 4 )); pkill -f "virtctl console $VM "; sleep 1
tr -d '\r' < ~/console-$VM.log | sed -E 's/\x1b\[[0-9;?]*[a-zA-Z]//g' | sed -n '/^==BEGIN/,/^==END/p'
REMOTE
