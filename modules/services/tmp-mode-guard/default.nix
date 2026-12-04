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
#      reads /tmp's mode; when it is not 1777 it logs a loud warning via
#      `logger -t tmp-mode-guard` naming the observed mode and restores 1777 via
#      the tmpmode-restore helper. Purpose: stop the breakage while the culprit
#      is unknown.
#
# Measured 2026-12-04 with the old watch rule (`-w /tmp -p a -k tmpmode`): records
# were SYSCALL-only (no type=PATH), so the changed object was never named, and the
# guard's own restore appeared as comm="chmod", polluting the culprit search. The
# path-based rules below emit name="/tmp" PATH records, and the restore binary
# below makes the guard's own records read comm="tmpmode-restore".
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
  # warn loudly and restore 1777 through the uniquely-named helper.
  # No state is written under /tmp.
  guardScript = pkgs.writeShellScript "tmp-mode-guard" ''
    mode="$(${pkgs.coreutils}/bin/stat -c '%a' /tmp)"
    if [ "$mode" != "1777" ]; then
      ${pkgs.util-linux}/bin/logger -t tmp-mode-guard \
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
