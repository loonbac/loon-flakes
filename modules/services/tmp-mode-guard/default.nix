# Module "services/tmp-mode-guard": instrumentation + guard for the intermittent
# loss of /tmp's 1777 mode (observed 2026-12-04: /tmp became 0700 root:root twice,
# breaking mkdtemp/node --test/cross-session messaging with EACCES).
#
# ROOT CAUSE IS UNKNOWN. This module is NOT a root-cause fix. It provides two
# clearly separate behaviours:
#
#   1. INSTRUMENTATION (diagnostic): a path-based kernel audit rule on the /tmp
#      inode with the stable key "tmpmode". The audit daemon (enabled via the
#      declarative security.auditd option) forwards events to the journal, so
#      `journalctl -g tmpmode` / `ausearch -k tmpmode -i` show the pid, comm and
#      exe of whatever changes /tmp's mode, and the PATH record names the object
#      (name="/tmp"). Purpose: identify the writer.
#
#   2. GUARD (mitigation): a oneshot service on a 1-minute timer (AccuracySec 15s)
#      reads /tmp's mode; when it is not 1777 it captures the audit provenance of
#      the change (comm/exe/pid/ppid/uid of the culprit, paired by audit serial),
#      logs it on one line via `logger -t tmp-mode-guard`, and restores 1777 via
#      the tmpmode-restore helper. Purpose: stop the breakage while the culprit
#      is unknown, and leave usable provenance of who caused each drift.
#
# Measured 2026-12-04 with the old watch rule (`-w /tmp -p a -k tmpmode`): records
# were SYSCALL-only (no type=PATH), so the changed object was never named, and the
# guard's own restore appeared as comm="chmod", polluting the culprit search. The
# path-based rules below emit name="/tmp" PATH records, and the restore binary
# below makes the guard's own records read comm="tmpmode-restore".
#
# Also measured 2026-12-04: the PATH record of a /tmp attribute change does NOT
# carry the "tmpmode" key (`journalctl -g tmpmode` finds no name="/tmp"), so the
# guard matches the object by name, not by key. PATH and SYSCALL records of one
# event reach the journal as separate entries. Measured 2026-12-04: this
# journald does NOT keep the "msg=audit(<sec>.<msec>:<serial>)" prefix in
# MESSAGE, so text-matching on it finds nothing. The serial is instead exposed
# as the structured journal field _AUDIT_ID (shared by the PATH and SYSCALL
# records of one event), and the audit payload as structured fields
# (_AUDIT_TYPE_NAME, _COMM, _EXE, _PID, _PPID, _UID, _AUDIT_FIELD_*), so the
# guard pairs records on _AUDIT_ID and reads the culprit from those fields.
#
# Deliberate-test opt-out: the guard previously erased the provenance of deliberate
# `chmod 700 /tmp` tests (it repaired them and logged only a generic warning). A
# marker — /run/tmp-mode-guard.test, or TMP_MODE_GUARD_TEST=1 in the environment
# (e.g. `systemctl set-environment TMP_MODE_GUARD_TEST=1` before a manual
# `systemctl start tmp-mode-guard.service`) — makes the guard log under the distinct
# tag "tmp-mode-guard-test", so `journalctl -t tmp-mode-guard` shows only
# unexplained drift. /run was chosen over /tmp because a consumer forbids the guard
# from writing state under /tmp; /run is tmpfs, so the marker needs no setup, no
# persistence, and disappears on reboot. The guard itself only reads the marker.
#
# LIMIT: this guard covers system-level drift of /tmp's mode only. The same
# breakage (EACCES on temp files) also appears when a caller falls back to /tmp
# because TMPDIR is unset in its environment; that per-process failure mode is NOT
# visible to this guard and is not fixed here.
#
# The canonical mode rule stays in modules/system/default.nix
# (`z /tmp 1777 root root -`); this module only matches that target mode and does
# not replace or alter that rule.
{ pkgs, ... }:

let
  # The restore is a tiny compiled binary named "tmpmode-restore" (15 chars =
  # the kernel's TASK_COMM_LEN-1 limit for comm), not a shell script: audit's
  # comm comes from the task's comm, and a script would exec chmod as a child
  # whose comm ("chmod") would appear in the record instead. A binary named
  # tmpmode-restore makes the guard's own restore unmistakable in the audit
  # stream (comm="tmpmode-restore", exe=".../bin/tmpmode-restore").
  restoreSrc = pkgs.writeText "tmpmode-restore.c" ''
    #include <sys/stat.h>
    int main(void) { return chmod("/tmp", 01777); }
  '';
  restore = pkgs.runCommandCC "tmpmode-restore" { } ''
    mkdir -p "$out/bin"
    cc -O2 -o "$out/bin/tmpmode-restore" ${restoreSrc}
  '';

  # Minimal, dependency-free guard: stat the mode, and only when it drifted,
  # capture the audit provenance, warn loudly, and restore 1777 through the
  # uniquely-named helper.
  # No state is written under /tmp: the audit trail is read from the journal and
  # the only on-disk marker (the deliberate-test opt-out) lives in /run.
  guardScript = pkgs.writeShellScript "tmp-mode-guard" ''
    journalctl=${pkgs.systemd}/bin/journalctl
    mode="$(${pkgs.coreutils}/bin/stat -c '%a' /tmp)"
    if [ "$mode" != "1777" ]; then
      # Deliberate-test opt-out: distinct tag so a manual breakage test does not
      # pollute the real-drift log (`journalctl -t tmp-mode-guard`).
      if [ -e /run/tmp-mode-guard.test ] || [ "''${TMP_MODE_GUARD_TEST:-}" = "1" ]; then
        tag=tmp-mode-guard-test
      else
        tag=tmp-mode-guard
      fi

      # --- Provenance, captured BEFORE the restore ---------------------------
      # The PATH record of a /tmp attribute change names the object but does NOT
      # carry the "tmpmode" key (measured 2026-12-04), so match by object name.
      # Keep the last audit records of the window. Measured 2026-12-04: this
      # journald does NOT keep the "msg=audit(<ts>:<serial>)" prefix in
      # MESSAGE, so text-matching on it finds nothing. The audit serial is the
      # structured journal field _AUDIT_ID, shared by the PATH and SYSCALL
      # records of one event; the payload fields are structured too
      # (_AUDIT_TYPE_NAME, _COMM, _EXE, _PID, _PPID, _UID, _AUDIT_FIELD_*).
      # Pair on _AUDIT_ID and read the culprit from the structured fields; all
      # JSON field extraction goes through jq. `$mode` above is the observed
      # mode; the mode the writer requested lives in the SYSCALL's _AUDIT_FIELD
      # arguments.
      jq=${pkgs.jq}/bin/jq
      dump="$("$journalctl" --since '-5min' --no-pager -o json 2>/dev/null \
        | "$jq" -c 'select(._AUDIT_ID != null)' | tail -n 400)"
      # The PATH record carries the object name only in its MESSAGE text
      # (name="/tmp"); that textual match is used here and only here.
      serials="$(printf '%s\n' "$dump" | grep -F 'name=\"/tmp\"' \
        | "$jq" -r '._AUDIT_ID' | tail -n 3)"
      if [ -n "$serials" ]; then
        for serial in $serials; do
          syscall="$(printf '%s\n' "$dump" | "$jq" -c --arg s "$serial" \
            'select(._AUDIT_ID == $s and ._AUDIT_TYPE_NAME == "SYSCALL")' | tail -n 1)"
          [ -n "$syscall" ] || continue
          culprit="$("$jq" -r '
            "comm=\(._COMM // "-") exe=\(._EXE // "-") pid=\(._PID // "-")" +
            " ppid=\(._PPID // "-") uid=\(._UID // "-")" +
            (if ._AUDIT_FIELD_KEY then " key=\(._AUDIT_FIELD_KEY)" else "" end) +
            (if ._AUDIT_FIELD_SYSCALL then " syscall=\(._AUDIT_FIELD_SYSCALL)" else "" end)
          ' <<<"$syscall")"
          ${pkgs.util-linux}/bin/logger -t "$tag" \
            "drift: /tmp mode=$mode (expected 1777); audit[$serial] culprit: $culprit"
        done
      else
        ${pkgs.util-linux}/bin/logger -t "$tag" \
          "drift: /tmp mode=$mode (expected 1777); no name=\"/tmp\" audit record in the last 5min"
      fi

      ${pkgs.util-linux}/bin/logger -t "$tag" \
        "WARNING: /tmp mode is $mode (expected 1777); restoring 1777"
      ${restore}/bin/tmpmode-restore
    fi
  '';
in
{
  # --- 1. Instrumentation (diagnostic only; identifies the writer) ---------
  # Declarative NixOS options: security.auditd enables the kernel audit
  # subsystem (security.audit.enable via mkDefault) and runs auditd, whose
  # default syslog plugin lands audit records in the journal.
  security.auditd.enable = true;

  security.audit.rules = [
    # Path-based exit rule (syscall form; the -w watch form is deprecated per
    # auditctl(8)). -F path= matches the inode of /tmp itself only —
    # audit.rules(7) contrasts path ("against a specific inode") with dir
    # ("a directory tree") — so each event carries a PATH record with
    # name="/tmp" and chmod/chown of entries inside /tmp do not match.
    # perm=a selects the attribute-change syscalls (chmod/fchmodat/chown/...),
    # the only class that can explain a 1777 -> 0700 drift. arch must precede
    # perm (auditctl(8)); the arch=b32 twin follows the bi-arch guidance in
    # auditctl(8) ("write 2 rules, one with arch equal to b32 and one with b64")
    # and the shipped examples (share/audit-rules/30-stig.rules), and is
    # harmless on x86_64: it only additionally matches 32-bit syscalls, which
    # the kernel can execute on this platform.
    "-a always,exit -F arch=b64 -F path=/tmp -F perm=a -k tmpmode"
    "-a always,exit -F arch=b32 -F path=/tmp -F perm=a -k tmpmode"
  ];

  # --- 2. Guard (mitigation only; restores the mode, does not find cause) ---
  systemd.services.tmp-mode-guard = {
    description = "Restore /tmp mode to 1777 when it drifts (mitigation; root cause still unknown)";
    serviceConfig = {
      Type = "oneshot";
      ExecStart = guardScript;
      # No Restart=: a timer-driven oneshot must not run forever.
    };
  };

  systemd.timers.tmp-mode-guard = {
    description = "Check /tmp mode every minute and restore 1777 if needed";
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = "minutely";
      AccuracySec = "15s";
    };
  };
}
