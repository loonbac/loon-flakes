#define _GNU_SOURCE
#include <dirent.h>
#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <spawn.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <unistd.h>

#ifndef COMPAT_SO_PATH
#error "COMPAT_SO_PATH must be defined"
#endif

static const char *skip_libs[] = {
    "librt.so.1", "libcrypt.so.1", "libpthread.so.0", "libc.so.6",
    "ld-linux-x86-64.so.2", "ld-linux.so.2", "libm.so.6", "libdl.so.2",
    "libresolv.so.2", "libutil.so.1", "libnsl.so.1", "libanl.so.1",
    "libBrokenLocale.so.1", "libmvec.so.1", "libthread_db.so.1", NULL,
};

static bool is_skipped(const char *name) {
    for (const char **p = skip_libs; *p; ++p)
        if (strcmp(name, *p) == 0) return true;
    return false;
}

static bool is_aurora_process(void) {
    char buf[PATH_MAX];
    ssize_t n = readlink("/proc/self/exe", buf, sizeof(buf) - 1);
    if (n <= 0) return false;
    buf[n] = '\0';
    const char *base = strrchr(buf, '/');
    base = base ? base + 1 : buf;
    return strcmp(base, "aurora") == 0;
}

__attribute__((constructor)) static void compat_init(void) {
    /* Keep LD_PRELOAD only in Aurora itself; the hook stays mapped here and
       re-adds it only for the game process that needs shadowing. */
    if (!is_aurora_process()) unsetenv("LD_PRELOAD");
}

static uint64_t fnv1a(const char *s) {
    uint64_t h = 1469598103934665603ULL;
    while (*s) { h ^= (unsigned char)*s++; h *= 1099511628211ULL; }
    return h;
}

static bool is_elf_executable(const char *path) {
    struct stat st;
    if (stat(path, &st) != 0 || !S_ISREG(st.st_mode)) return false;
    if ((st.st_mode & 0111) == 0) return false;
    int fd = open(path, O_RDONLY);
    if (fd < 0) return false;
    unsigned char magic[4];
    ssize_t n = read(fd, magic, sizeof(magic));
    close(fd);
    return n == 4 && magic[0] == 0x7f && magic[1] == 'E' &&
           magic[2] == 'L' && magic[3] == 'F';
}

static bool copy_file(const char *src, const char *dst) {
    int in = open(src, O_RDONLY);
    if (in < 0) return false;
    int out = open(dst, O_WRONLY | O_CREAT | O_TRUNC, 0755);
    if (out < 0) { close(in); return false; }
    char buf[65536];
    ssize_t r;
    bool ok = true;
    while ((r = read(in, buf, sizeof(buf))) > 0) {
        ssize_t off = 0;
        while (off < r) {
            ssize_t w = write(out, buf + off, (size_t)(r - off));
            if (w <= 0) { ok = false; break; }
            off += w;
        }
        if (!ok) break;
    }
    if (r < 0) ok = false;
    close(in);
    close(out);
    return ok;
}

static bool ensure_shadow(const char *game_dir, char *shadow, size_t shadow_sz) {
    const char *runtime = getenv("XDG_RUNTIME_DIR");
    if (!runtime || !*runtime) runtime = "/tmp";
    char base[PATH_MAX];
    snprintf(base, sizeof(base), "%s/aurora-native-compat-%u", runtime, (unsigned)getuid());
    mkdir(base, 0700);
    snprintf(shadow, shadow_sz, "%s/%016llx", base, (unsigned long long)fnv1a(game_dir));
    if (mkdir(shadow, 0700) != 0 && errno != EEXIST) return false;

    DIR *d = opendir(game_dir);
    if (!d) return false;
    struct dirent *de;
    while ((de = readdir(d)) != NULL) {
        if (strcmp(de->d_name, ".") == 0 || strcmp(de->d_name, "..") == 0) continue;
        if (is_skipped(de->d_name)) continue;
        char src[PATH_MAX], dst[PATH_MAX];
        snprintf(src, sizeof(src), "%s/%s", game_dir, de->d_name);
        snprintf(dst, sizeof(dst), "%s/%s", shadow, de->d_name);
        struct stat st;
        if (lstat(src, &st) != 0) continue;
        unlink(dst);
        if (S_ISREG(st.st_mode) && is_elf_executable(src)) {
            if (!copy_file(src, dst)) symlink(src, dst);
        } else {
            if (symlink(src, dst) != 0) { /* ignore */ }
        }
    }
    closedir(d);
    return true;
}

/* Returns malloc'd replacement path, or NULL when no shadowing is needed. */
static char *resolve_shadow(const char *path, bool *shadowed) {
    *shadowed = false;
    if (!path || !*path) return NULL;
    char full[PATH_MAX];
    if (path[0] == '/') {
        snprintf(full, sizeof(full), "%s", path);
    } else {
        char cwd[PATH_MAX];
        if (!getcwd(cwd, sizeof(cwd))) return NULL;
        snprintf(full, sizeof(full), "%s/%s", cwd, path);
    }
    const char *marker = strstr(full, "/steamapps/common/");
    if (!marker) return NULL;
    const char *start = marker + strlen("/steamapps/common/");
    const char *slash = strchr(start, '/');
    if (!slash) return NULL;
    size_t dir_len = (size_t)(slash - full);
    char game_dir[PATH_MAX];
    if (dir_len >= sizeof(game_dir)) return NULL;
    memcpy(game_dir, full, dir_len);
    game_dir[dir_len] = '\0';

    char probe[PATH_MAX];
    bool has_old = false;
    const char *probes[] = { "librt.so.1", "libcrypt.so.1", "ld-linux-x86-64.so.2", NULL };
    for (const char **p = probes; *p && !has_old; ++p) {
        snprintf(probe, sizeof(probe), "%s/%s", game_dir, *p);
        if (access(probe, F_OK) == 0) has_old = true;
    }
    if (!has_old) return NULL;

    char shadow[PATH_MAX];
    if (!ensure_shadow(game_dir, shadow, sizeof(shadow))) return NULL;
    size_t shadow_len = strlen(shadow);
    size_t rest_len = strlen(full + dir_len);
    char *out = malloc(shadow_len + rest_len + 1);
    if (!out) return NULL;
    memcpy(out, shadow, shadow_len);
    memcpy(out + shadow_len, full + dir_len, rest_len + 1);
    *shadowed = true;
    return out;
}

/* Build env copy without LD_PRELOAD (or with COMPAT_SO_PATH when keep is true). */
static char **build_env(char *const envp[], bool keep_preload) {
    if (!envp) return NULL;
    size_t n = 0;
    while (envp[n]) ++n;
    char **out = calloc(n + 2, sizeof(char *));
    if (!out) return NULL;
    size_t j = 0;
    bool found = false;
    for (size_t i = 0; i < n; ++i) {
        if (strncmp(envp[i], "LD_PRELOAD=", 11) == 0) {
            if (!keep_preload) continue;
            found = true;
        }
        out[j++] = envp[i];
    }
    if (keep_preload && !found) {
        size_t len = strlen("LD_PRELOAD=") + strlen(COMPAT_SO_PATH) + 1;
        char *v = malloc(len);
        if (v) {
            snprintf(v, len, "LD_PRELOAD=%s", COMPAT_SO_PATH);
            out[j++] = v;
        }
    }
    out[j] = NULL;
    return out;
}

typedef int (*execve_t)(const char *, char *const[], char *const[]);
typedef int (*execv_t)(const char *, char *const[]);
typedef int (*execvp_t)(const char *, char *const[]);
typedef int (*execvpe_t)(const char *, char *const[], char *const[]);
typedef int (*posix_spawn_t)(pid_t *, const char *, const posix_spawn_file_actions_t *,
                             const posix_spawnattr_t *, char *const[], char *const[]);
typedef int (*posix_spawnp_t)(pid_t *, const char *, const posix_spawn_file_actions_t *,
                              const posix_spawnattr_t *, char *const[], char *const[]);

int execve(const char *path, char *const argv[], char *const envp[]) {
    static execve_t real;
    if (!real) real = (execve_t)dlsym(RTLD_NEXT, "execve");
    bool shadowed = false;
    char *rp = resolve_shadow(path, &shadowed);
    char **env = build_env(envp, shadowed);
    int r = real(rp ? rp : path, argv, env ? env : envp);
    free(rp); free(env);
    return r;
}

int execv(const char *path, char *const argv[]) {
    static execv_t real;
    if (!real) real = (execv_t)dlsym(RTLD_NEXT, "execv");
    bool shadowed = false;
    char *rp = resolve_shadow(path, &shadowed);
    return real(rp ? rp : path, argv);
}

int execvp(const char *file, char *const argv[]) {
    static execvp_t real;
    if (!real) real = (execvp_t)dlsym(RTLD_NEXT, "execvp");
    bool shadowed = false;
    char *rp = resolve_shadow(file, &shadowed);
    return real(rp ? rp : file, argv);
}

int execvpe(const char *file, char *const argv[], char *const envp[]) {
    static execvpe_t real;
    if (!real) real = (execvpe_t)dlsym(RTLD_NEXT, "execvpe");
    bool shadowed = false;
    char *rp = resolve_shadow(file, &shadowed);
    char **env = build_env(envp, shadowed);
    int r = real(rp ? rp : file, argv, env ? env : envp);
    free(rp); free(env);
    return r;
}

int posix_spawn(pid_t *pid, const char *path, const posix_spawn_file_actions_t *fa,
                const posix_spawnattr_t *attr, char *const argv[], char *const envp[]) {
    static posix_spawn_t real;
    if (!real) real = (posix_spawn_t)dlsym(RTLD_NEXT, "posix_spawn");
    bool shadowed = false;
    char *rp = resolve_shadow(path, &shadowed);
    char **env = build_env(envp, shadowed);
    int r = real(pid, rp ? rp : path, fa, attr, argv, env ? env : envp);
    free(rp); free(env);
    return r;
}

int posix_spawnp(pid_t *pid, const char *file, const posix_spawn_file_actions_t *fa,
                 const posix_spawnattr_t *attr, char *const argv[], char *const envp[]) {
    static posix_spawnp_t real;
    if (!real) real = (posix_spawnp_t)dlsym(RTLD_NEXT, "posix_spawnp");
    bool shadowed = false;
    char *rp = resolve_shadow(file, &shadowed);
    char **env = build_env(envp, shadowed);
    int r = real(pid, rp ? rp : file, fa, attr, argv, env ? env : envp);
    free(rp); free(env);
    return r;
}
