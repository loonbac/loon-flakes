# Module "services/tmp-mode-guard": instrumentation + guard for the intermittent
# loss of /tmp's 1777 mode (observed 2026-12-04: /tmp became 0700 root:root twice,
# breaking mkdtemp/node --test/cross-session messaging with EACCES).
#
# ROOT CAUSE IS UNKNOWN. This module is NOT a root-cause fix. It provides two
# clearly separate behaviours:
#
#   1. INSTRUMENTATION (diagnostic): a kernel audit watch on /tmp attribute/write
#      changes with the stable key "tmpmode". The audit daemon (enabled via the
#      declarative security.auditd option) forwards events to the journal, so
#      `journalctl -g tmpmode` / `ausearch -k tmpmode -i` show the pid, comm and
#      exe of whatever changes /tmp's mode. Purpose: identify the writer.
#
#   2. GUARD (mitigation): a oneshot service on a 1-minute timer (AccuracySec 15s)
#      reads /tmp's mode; when it is not 1777 it logs a loud warning via
#      `logger -t tmp-mode-guard` naming the observed mode and restores 1777 with
#      chmod. Purpose: stop the breakage while the culprit is unknown.
#
# The canonical mode rule stays in modules/system/default.nix
# (`z /tmp 1777 root root -`); this module only matches that target mode and does
# not replace or alter that rule.
{ pkgs, ... }:

let
  # Minimal, dependency-free guard: stat the mode, and only when it drifted,
  # warn loudly and restore 1777. No shell state beyond the single read.
  guardScript = pkgs.writeShellScript "tmp-mode-guard" ''
    mode="$(${pkgs.coreutils}/bin/stat -c '%a' /tmp)"
    if [ "$mode" != "1777" ]; then
      ${pkgs.util-linux}/bin/logger -t tmp-mode-guard \
        "WARNING: /tmp mode is $mode (expected 1777); restoring 1777"
      ${pkgs.coreutils}/bin/chmod 1777 /tmp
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
    # Watch /tmp itself for attribute changes only ("a" = chmod/chown).
    # Measured with "wa": 9122 records in 25s, dominated by openat/rename/
    # unlinkat from ordinary use of files inside /tmp. "a" alone isolates
    # chmod/chown, the only class that can explain a 1777 -> 0700 drift.
    "-w /tmp -p a -k tmpmode"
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
