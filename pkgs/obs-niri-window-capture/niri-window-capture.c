/*
 * Application capture for OBS Studio on niri, Windows-style.
 *
 * One source, one selection: the properties list picks a window (app_id +
 * title). Video comes from niri's direct ScreenCast D-Bus interface
 * (org.gnome.Mutter.ScreenCast.RecordWindow), which takes a window-id and
 * needs no portal dialog. Audio comes from obs-pipewire-audio-capture's
 * per-application source, selected by process name.
 *
 * If the app is not open, nothing is asked: the source stays empty and
 * connects by itself when the app appears (and reconnects when it returns).
 *
 * SPDX-License-Identifier: GPL-2.0-or-later
 */

#include <gio/gio.h>
#include <json-glib/json-glib.h>
#include <obs/obs-module.h>
#include <obs/util/platform.h>
#include <pipewire/core.h>
#include <pipewire/keys.h>
#include <pipewire/pipewire.h>
#include <spa/utils/dict.h>
#include <inttypes.h>
#include <string.h>
#include <stdlib.h>

OBS_DECLARE_MODULE()
OBS_MODULE_AUTHOR("loonbac")

#define MAX_WINDOWS 256
#define TARGET_SEPARATOR "\x1f"
#define DBUS_TIMEOUT_MS 5000
#define SCREENCAST_DEST "org.gnome.Mutter.ScreenCast"
#define SCREENCAST_ROOT "/org/gnome/Mutter/ScreenCast"
#define SCREENCAST_IFACE "org.gnome.Mutter.ScreenCast"
#define SCREENCAST_SESSION_IFACE "org.gnome.Mutter.ScreenCast.Session"
#define SCREENCAST_STREAM_IFACE "org.gnome.Mutter.ScreenCast.Stream"

typedef struct {
  guint64 id;
  gchar title[512];
  gchar app_id[256];
} niri_window_t;

typedef struct {
  obs_source_t *source;
  obs_source_t *video_source; /* pipewire-video-source child, may be NULL */
  obs_source_t *audio_source; /* pipewire_audio_application_capture, may be NULL */
  obs_data_t *settings;
  GThread *thread;
  GMutex mutex;
  GCond cond;
  gboolean stop_requested;
  gboolean showing;
  gboolean video_showing;
  gboolean audio_showing;
  gboolean capture_audio;
  gboolean audio_logged;
  /* Tracker-thread only (serial the video child currently targets). */
  guint64 applied_serial;
  GDBusConnection *thread_db;
  GMainContext *thread_ctx;
  gchar *session_path;
  gchar *stream_path;
  gulong signal_sub;
  guint64 active_window_id;
  gint64 next_attempt;
  guint32 pw_node_id;
  guint64 pw_serial;
} capture_data_t;

static gboolean should_stop(capture_data_t *data) {
  gboolean stop;
  g_mutex_lock(&data->mutex);
  stop = data->stop_requested;
  g_mutex_unlock(&data->mutex);
  return stop;
}

static gint fetch_windows(niri_window_t *windows, gint capacity) {
  GError *error = NULL;
  GVariant *response = NULL;
  GVariant *window_map = NULL;
  GDBusConnection *dbus = g_bus_get_sync(G_BUS_TYPE_SESSION, NULL, &error);
  gint count = 0;

  if (error != NULL) {
    blog(LOG_WARNING, "[niri-application-capture] D-Bus: %s", error->message);
    g_clear_error(&error);
    return 0;
  }

  response = g_dbus_connection_call_sync(
      dbus, "org.gnome.Shell.Introspect", "/org/gnome/Shell/Introspect",
      "org.gnome.Shell.Introspect", "GetWindows", NULL,
      G_VARIANT_TYPE("(a{ta{sv}})"), G_DBUS_CALL_FLAGS_NONE, DBUS_TIMEOUT_MS,
      NULL, &error);

  if (error != NULL) {
    blog(LOG_WARNING, "[niri-application-capture] Window list: %s",
         error->message);
    g_clear_error(&error);
    goto cleanup;
  }

  g_variant_get(response, "(@a{ta{sv}})", &window_map);
  GVariantIter iterator;
  GVariant *properties;
  guint64 id;
  g_variant_iter_init(&iterator, window_map);

  while (count < capacity &&
         g_variant_iter_next(&iterator, "{t@a{sv}}", &id, &properties)) {
    const gchar *title = NULL;
    const gchar *app_id = NULL;
    g_variant_lookup(properties, "title", "&s", &title);
    g_variant_lookup(properties, "app-id", "&s", &app_id);
    if (title != NULL && app_id != NULL && app_id[0] != '\0' &&
        g_strcmp0(app_id, "com.obsproject.Studio.desktop") != 0) {
      windows[count].id = id;
      g_strlcpy(windows[count].title, title, sizeof(windows[count].title));
      g_strlcpy(windows[count].app_id, app_id,
                sizeof(windows[count].app_id));
      count++;
    }
    g_variant_unref(properties);
  }

cleanup:
  if (window_map != NULL)
    g_variant_unref(window_map);
  if (response != NULL)
    g_variant_unref(response);
  if (dbus != NULL)
    g_object_unref(dbus);
  return count;
}

static gchar *make_target(const niri_window_t *window) {
  return g_strdup_printf("%s" TARGET_SEPARATOR "%s", window->app_id,
                         window->title);
}

static void split_target(const gchar *target, gchar **app_id, gchar **title) {
  *app_id = NULL;
  *title = NULL;
  if (target == NULL || target[0] == '\0')
    return;
  const gchar *separator = strchr(target, '\x1f');
  if (separator == NULL) {
    *app_id = g_strdup(target);
    return;
  }
  *app_id = g_strndup(target, separator - target);
  *title = g_strdup(separator + 1);
}

/* Best-effort process name for the per-application audio capture. The
 * setting stays editable because some apps do not expose their window's
 * app_id as their audio process name (Proton games run under the Wine
 * preloader, Minecraft under java). */
static gchar *derive_audio_target(const gchar *app_id) {
  if (app_id == NULL || app_id[0] == '\0')
    return g_strdup("");
  if (g_str_has_prefix(app_id, "steam_app_"))
    return g_strdup("wine64-preloader");
  if (strstr(app_id, "minecraft") != NULL)
    return g_strdup("java");

  gchar *s = g_strdup(app_id);
  if (g_str_has_suffix(s, ".desktop"))
    s[strlen(s) - strlen(".desktop")] = '\0';
  const gchar *last = strrchr(s, '.');
  const gchar *bin = last != NULL ? last + 1 : s;
  gchar *result = g_strdup(bin);
  g_free(s);
  return result;
}

static gchar *effective_audio_target(obs_data_t *settings) {
  const char *explicit = obs_data_get_string(settings, "audio_target");
  if (explicit != NULL && explicit[0] != '\0')
    return g_strdup(explicit);

  gchar *app_id = NULL;
  gchar *title = NULL;
  split_target(obs_data_get_string(settings, "target"), &app_id, &title);
  g_free(title);
  gchar *result = derive_audio_target(app_id);
  g_free(app_id);
  return result;
}

static guint64 resolve_window_id(capture_data_t *data) {
  const gchar *target = obs_data_get_string(data->settings, "target");
  gchar *wanted_app_id = NULL;
  gchar *wanted_title = NULL;
  niri_window_t windows[MAX_WINDOWS] = {0};
  guint64 fallback = 0;

  split_target(target, &wanted_app_id, &wanted_title);
  if (wanted_app_id == NULL || wanted_app_id[0] == '\0')
    goto cleanup;

  gint count = fetch_windows(windows, MAX_WINDOWS);
  for (gint i = 0; i < count; i++) {
    if (g_strcmp0(windows[i].app_id, wanted_app_id) != 0)
      continue;
    if (fallback == 0)
      fallback = windows[i].id;
    if (wanted_title != NULL && wanted_title[0] != '\0' &&
        g_strcmp0(windows[i].title, wanted_title) == 0) {
      fallback = windows[i].id;
      break;
    }
  }

cleanup:
  g_free(wanted_app_id);
  g_free(wanted_title);
  return fallback;
}

/* ------------------------------------------------------------------ */
/* PipeWire serial lookup                                             */

typedef struct {
  guint32 want;
  guint64 serial;
  volatile gint found;
} serial_lookup_t;

static void serial_global(void *user_data, guint32 id, guint32 permissions,
                          const char *type, guint32 version,
                          const struct spa_dict *props) {
  UNUSED_PARAMETER(permissions);
  UNUSED_PARAMETER(version);
  serial_lookup_t *lookup = user_data;
  if (id != lookup->want)
    return;
  if (strcmp(type, PW_TYPE_INTERFACE_Node) != 0)
    return;
  const char *serial = spa_dict_lookup(props, PW_KEY_OBJECT_SERIAL);
  if (serial != NULL && serial[0] != '\0') {
    lookup->serial = strtoull(serial, NULL, 10);
    lookup->found = 1;
  }
}

static const struct pw_registry_events serial_events = {
    .global = serial_global,
};

static guint64 lookup_node_serial(guint32 node_id) {
  serial_lookup_t lookup = {0};
  lookup.want = node_id;

  struct pw_thread_loop *loop = pw_thread_loop_new(NULL, NULL);
  if (loop == NULL)
    return 0;
  struct pw_context *ctx =
      pw_context_new(pw_thread_loop_get_loop(loop), NULL, 0);
  if (ctx == NULL) {
    pw_thread_loop_destroy(loop);
    return 0;
  }
  if (pw_thread_loop_start(loop) < 0) {
    pw_context_destroy(ctx);
    pw_thread_loop_destroy(loop);
    return 0;
  }

  pw_thread_loop_lock(loop);
  struct pw_core *core = pw_context_connect(ctx, NULL, 0);
  struct pw_registry *registry = NULL;
  struct spa_hook hook = {0};
  if (core != NULL) {
    registry = pw_core_get_registry(core, PW_VERSION_REGISTRY, 0);
    pw_registry_add_listener(registry, &hook, &serial_events, &lookup);
    pw_core_sync(core, PW_ID_CORE, 0);
    pw_thread_loop_wait(loop);
  }
  pw_thread_loop_unlock(loop);

  for (gint i = 0; i < 40 && !lookup.found; i++)
    os_sleep_ms(50);

  pw_thread_loop_lock(loop);
  if (registry != NULL)
    spa_hook_remove(&hook);
  pw_context_destroy(ctx);
  pw_thread_loop_unlock(loop);
  pw_thread_loop_stop(loop);
  pw_thread_loop_destroy(loop);
  return lookup.serial;
}

/* ------------------------------------------------------------------ */
/* Video child (obs-pwvideo)                                          */

static void destroy_video_child(capture_data_t *data) {
  g_mutex_lock(&data->mutex);
  obs_source_t *old = data->video_source;
  gboolean was_showing = data->video_showing;
  data->video_source = NULL;
  data->video_showing = FALSE;
  data->applied_serial = 0;
  g_mutex_unlock(&data->mutex);

  if (old != NULL) {
    obs_source_remove_active_child(data->source, old);
    if (was_showing)
      obs_source_dec_showing(old);
    obs_source_release(old);
  }
}

/* obs-pwvideo reads its target only at create time (its update callback
 * ignores it), so a new cast node means a new child keyed by serial. */
static void apply_video_serial(capture_data_t *data, guint64 serial) {
  obs_data_t *settings = obs_data_create();
  gchar buf[32];
  g_snprintf(buf, sizeof(buf), "%" G_GUINT64_FORMAT, serial);
  obs_data_set_string(settings, "target", buf);
  obs_source_t *child =
      obs_source_create_private("pipewire-video-source", NULL, settings);
  obs_data_release(settings);

  if (child == NULL) {
    blog(LOG_WARNING,
         "[niri-application-capture] pipewire-video-source unavailable "
         "(obs-pwvideo plugin missing?)");
    return;
  }

  g_mutex_lock(&data->mutex);
  obs_source_t *old = data->video_source;
  gboolean was_showing = data->video_showing;
  data->video_source = child;
  data->applied_serial = serial;
  if (data->showing && !data->video_showing) {
    obs_source_inc_showing(child);
    data->video_showing = TRUE;
  }
  if (data->showing)
    obs_source_add_active_child(data->source, child);
  g_mutex_unlock(&data->mutex);

  if (old != NULL) {
    obs_source_remove_active_child(data->source, old);
    if (was_showing)
      obs_source_dec_showing(old);
    obs_source_release(old);
  }
  blog(LOG_INFO, "[niri-application-capture] Video node serial %" G_GUINT64_FORMAT, serial);
}

/* ------------------------------------------------------------------ */
/* Direct niri ScreenCast session                                     */

static GVariant *cast_call(capture_data_t *data, const gchar *path,
                           const gchar *iface, const gchar *method,
                           GVariant *params, const GVariantType *reply_type) {
  GError *error = NULL;
  GVariant *result = g_dbus_connection_call_sync(
      data->thread_db, SCREENCAST_DEST, path, iface, method, params,
      reply_type, G_DBUS_CALL_FLAGS_NONE, DBUS_TIMEOUT_MS, NULL, &error);
  if (error != NULL) {
    blog(LOG_WARNING, "[niri-application-capture] %s: %s", method,
         error->message);
    g_clear_error(&error);
    return NULL;
  }
  return result;
}

static void on_pw_stream_added(GDBusConnection *connection,
                               const gchar *sender_name,
                               const gchar *object_path,
                               const gchar *interface_name,
                               const gchar *signal_name, GVariant *parameters,
                               gpointer user_data) {
  UNUSED_PARAMETER(connection);
  UNUSED_PARAMETER(sender_name);
  UNUSED_PARAMETER(object_path);
  UNUSED_PARAMETER(interface_name);
  UNUSED_PARAMETER(signal_name);
  capture_data_t *data = user_data;
  guint32 node_id = 0;
  g_variant_get(parameters, "(u)", &node_id);
  data->pw_node_id = node_id;
  blog(LOG_INFO, "[niri-application-capture] PipeWire node %" PRIu32,
       node_id);
  g_mutex_lock(&data->mutex);
  g_cond_broadcast(&data->cond);
  g_mutex_unlock(&data->mutex);
}

static void stop_cast_session(capture_data_t *data) {
  if (data->signal_sub != 0) {
    g_dbus_connection_signal_unsubscribe(data->thread_db, data->signal_sub);
    data->signal_sub = 0;
  }
  if (data->session_path != NULL) {
    GVariant *result = cast_call(data, data->session_path,
                                 SCREENCAST_SESSION_IFACE, "Stop", NULL, NULL);
    if (result != NULL)
      g_variant_unref(result);
  }
  g_free(data->session_path);
  data->session_path = NULL;
  g_free(data->stream_path);
  data->stream_path = NULL;
  data->pw_node_id = 0;
  data->pw_serial = 0;
  destroy_video_child(data);
}

static gboolean start_cast_session(capture_data_t *data, guint64 window_id) {
  GVariantBuilder builder;
  g_variant_builder_init(&builder, G_VARIANT_TYPE_VARDICT);
  GVariant *empty = g_variant_ref_sink(g_variant_builder_end(&builder));
  GVariant *params = g_variant_new("(@a{sv})", empty);
  GVariant *result = cast_call(data, SCREENCAST_ROOT, SCREENCAST_IFACE,
                               "CreateSession", params, G_VARIANT_TYPE("(o)"));
  g_variant_unref(params);
  if (result == NULL)
    return FALSE;
  const gchar *session = NULL;
  g_variant_get(result, "(&o)", &session);
  data->session_path = g_strdup(session);
  g_variant_unref(result);

  g_variant_builder_init(&builder, G_VARIANT_TYPE_VARDICT);
  g_variant_builder_add(&builder, "{sv}", "window-id",
                        g_variant_new_uint64(window_id));
  GVariant *dict = g_variant_ref_sink(g_variant_builder_end(&builder));
  params = g_variant_new("(@a{sv})", dict);
  result = cast_call(data, data->session_path, SCREENCAST_SESSION_IFACE,
                     "RecordWindow", params, G_VARIANT_TYPE("(o)"));
  g_variant_unref(params);
  if (result == NULL) {
    stop_cast_session(data);
    return FALSE;
  }
  const gchar *stream = NULL;
  g_variant_get(result, "(&o)", &stream);
  data->stream_path = g_strdup(stream);
  g_variant_unref(result);

  data->signal_sub = g_dbus_connection_signal_subscribe(
      data->thread_db, NULL, SCREENCAST_STREAM_IFACE, "PipeWireStreamAdded",
      data->stream_path, NULL, G_DBUS_SIGNAL_FLAGS_NONE, on_pw_stream_added,
      data, NULL);
  data->active_window_id = window_id;
  data->pw_node_id = 0;
  data->pw_serial = 0;

  result = cast_call(data, data->session_path, SCREENCAST_SESSION_IFACE,
                     "Start", NULL, NULL);
  if (result == NULL) {
    stop_cast_session(data);
    return FALSE;
  }
  g_variant_unref(result);
  blog(LOG_INFO,
       "[niri-application-capture] Cast started for window %" G_GUINT64_FORMAT,
       window_id);
  return TRUE;
}

static void wait_for_change(capture_data_t *data) {
  g_mutex_lock(&data->mutex);
  if (!data->stop_requested) {
    gint64 deadline =
        g_get_monotonic_time() + 250 * G_TIME_SPAN_MILLISECOND;
    g_cond_wait_until(&data->cond, &data->mutex, deadline);
  }
  g_mutex_unlock(&data->mutex);
}

static gpointer capture_thread(gpointer pointer) {
  capture_data_t *data = pointer;
  data->thread_ctx = g_main_context_new();
  g_main_context_push_thread_default(data->thread_ctx);

  GError *error = NULL;
  data->thread_db = g_bus_get_sync(G_BUS_TYPE_SESSION, NULL, &error);
  if (error != NULL) {
    blog(LOG_WARNING, "[niri-application-capture] D-Bus: %s", error->message);
    g_clear_error(&error);
  }

  while (!should_stop(data) && data->thread_db != NULL) {
    while (g_main_context_pending(data->thread_ctx))
      g_main_context_iteration(data->thread_ctx, FALSE);

    guint64 window_id = resolve_window_id(data);
    gint64 now = g_get_monotonic_time();

    if (window_id == 0) {
      if (data->session_path != NULL)
        stop_cast_session(data);
      data->active_window_id = 0;
    } else if (data->session_path == NULL) {
      if (window_id != data->active_window_id || now >= data->next_attempt) {
        data->active_window_id = window_id;
        if (!start_cast_session(data, window_id))
          data->next_attempt =
              g_get_monotonic_time() + 5 * G_TIME_SPAN_SECOND;
      }
    } else if (window_id != data->active_window_id) {
      stop_cast_session(data);
      data->active_window_id = window_id;
      if (!start_cast_session(data, window_id))
        data->next_attempt = g_get_monotonic_time() + 5 * G_TIME_SPAN_SECOND;
    }

    if (data->session_path != NULL && data->pw_node_id != 0 &&
        data->pw_serial == 0) {
      guint64 serial = lookup_node_serial(data->pw_node_id);
      if (serial != 0)
        data->pw_serial = serial;
    }
    if (data->pw_serial != 0 && data->pw_serial != data->applied_serial)
      apply_video_serial(data, data->pw_serial);

    wait_for_change(data);
  }

  if (data->session_path != NULL)
    stop_cast_session(data);
  if (data->thread_db != NULL) {
    g_object_unref(data->thread_db);
    data->thread_db = NULL;
  }
  g_main_context_pop_thread_default(data->thread_ctx);
  g_main_context_unref(data->thread_ctx);
  data->thread_ctx = NULL;
  return NULL;
}

static void start_tracker(capture_data_t *data) {
  g_mutex_lock(&data->mutex);
  if (data->thread == NULL) {
    data->stop_requested = FALSE;
    data->thread =
        g_thread_new("OBS niri application tracker", capture_thread, data);
  }
  g_mutex_unlock(&data->mutex);
}

static void stop_tracker(capture_data_t *data) {
  g_mutex_lock(&data->mutex);
  GThread *thread = data->thread;
  if (thread == NULL) {
    g_mutex_unlock(&data->mutex);
    return;
  }
  data->stop_requested = TRUE;
  g_cond_broadcast(&data->cond);
  g_mutex_unlock(&data->mutex);
  g_thread_join(thread);
  g_mutex_lock(&data->mutex);
  data->thread = NULL;
  g_mutex_unlock(&data->mutex);
}

/* ------------------------------------------------------------------ */
/* OBS source                                                        */

static const char *source_name(void *unused) {
  UNUSED_PARAMETER(unused);
  return "Captura de juego";
}

static void *source_create(obs_data_t *settings, obs_source_t *source) {
  capture_data_t *data = g_new0(capture_data_t, 1);
  data->source = source;
  data->settings = settings;
  obs_data_addref(settings);
  g_mutex_init(&data->mutex);
  g_cond_init(&data->cond);
  data->capture_audio = obs_data_get_bool(settings, "capture_audio");

  obs_data_t *audio_settings = obs_data_create();
  gchar *audio_target = effective_audio_target(settings);
  obs_data_set_string(audio_settings, "TargetName", audio_target);
  g_free(audio_target);
  data->audio_source = obs_source_create_private(
      "pipewire_audio_application_capture", NULL, audio_settings);
  obs_data_release(audio_settings);
  if (data->audio_source == NULL) {
    blog(LOG_WARNING,
         "[niri-application-capture] Application audio capture unavailable "
         "(obs-pipewire-audio-capture plugin missing?); video still works");
  }
  return data;
}

static void detach_child(capture_data_t *data, obs_source_t **child,
                         gboolean *showing) {
  g_mutex_lock(&data->mutex);
  obs_source_t *source = *child;
  gboolean was_showing = *showing;
  *child = NULL;
  *showing = FALSE;
  g_mutex_unlock(&data->mutex);
  if (source != NULL) {
    obs_source_remove_active_child(data->source, source);
    if (was_showing)
      obs_source_dec_showing(source);
    obs_source_release(source);
  }
}

static void source_destroy(void *pointer) {
  capture_data_t *data = pointer;
  stop_tracker(data);
  detach_child(data, &data->video_source, &data->video_showing);
  detach_child(data, &data->audio_source, &data->audio_showing);
  obs_data_release(data->settings);
  g_mutex_clear(&data->mutex);
  g_cond_clear(&data->cond);
  g_free(data);
}

static void source_defaults(obs_data_t *settings) {
  obs_data_set_default_string(settings, "target", "");
  /* Kept so older scene collections load unchanged; no longer used. */
  obs_data_set_default_string(settings, "RestoreToken", "");
  obs_data_set_default_bool(settings, "capture_audio", true);
  obs_data_set_default_string(settings, "audio_target", "");
}

static obs_properties_t *source_properties(void *pointer) {
  capture_data_t *data = pointer;
  obs_properties_t *properties = obs_properties_create();
  obs_property_t *target =
      obs_properties_add_list(properties, "target", "Aplicación / ventana",
                              OBS_COMBO_TYPE_LIST, OBS_COMBO_FORMAT_STRING);
  obs_property_list_add_string(target, "— Selecciona una ventana —", "");

  niri_window_t windows[MAX_WINDOWS] = {0};
  gint count = fetch_windows(windows, MAX_WINDOWS);
  const gchar *saved = obs_data_get_string(data->settings, "target");
  gboolean saved_is_present = saved == NULL || saved[0] == '\0';
  for (gint i = 0; i < count; i++) {
    gchar *value = make_target(&windows[i]);
    gchar *label =
        g_strdup_printf("%s — %s", windows[i].title, windows[i].app_id);
    obs_property_list_add_string(target, label, value);
    if (g_strcmp0(saved, value) == 0)
      saved_is_present = TRUE;
    g_free(label);
    g_free(value);
  }
  if (!saved_is_present) {
    gchar *app_id = NULL;
    gchar *title = NULL;
    split_target(saved, &app_id, &title);
    gchar *label = g_strdup_printf(
        "[No está abierta] %s — %s",
        title != NULL && title[0] != '\0' ? title : app_id, app_id);
    obs_property_list_add_string(target, label, saved);
    g_free(label);
    g_free(app_id);
    g_free(title);
  }

  obs_properties_add_bool(properties, "capture_audio",
                          "Capturar también el audio de la aplicación");
  obs_properties_add_text(
      properties, "audio_target",
      "Audio: proceso/nombre (vacío = se deduce de la ventana)", OBS_TEXT_DEFAULT);
  obs_properties_add_text(
      properties, "note",
      "Captura directa de niri, sin diálogo del sistema. Si la app está "
      "cerrada, la fuente queda vacía y se conecta sola cuando la abras. "
      "Para Proton/Wine prueba «wine64-preloader» y para Minecraft «java» "
      "en el campo de audio si no se deduce bien.",
      OBS_TEXT_INFO);
  return properties;
}

static void sync_audio_showing(capture_data_t *data, gboolean want) {
  g_mutex_lock(&data->mutex);
  data->capture_audio = want;
  if (data->showing && data->audio_source != NULL) {
    if (want && !data->audio_showing) {
      obs_source_inc_showing(data->audio_source);
      data->audio_showing = TRUE;
      obs_source_add_active_child(data->source, data->audio_source);
    } else if (!want && data->audio_showing) {
      obs_source_remove_active_child(data->source, data->audio_source);
      obs_source_dec_showing(data->audio_source);
      data->audio_showing = FALSE;
    }
  }
  g_mutex_unlock(&data->mutex);
}

static void source_update(void *pointer, obs_data_t *settings) {
  capture_data_t *data = pointer;

  if (data->audio_source != NULL) {
    obs_data_t *audio_settings = obs_data_create();
    gchar *audio_target = effective_audio_target(settings);
    obs_data_set_string(audio_settings, "TargetName", audio_target);
    g_free(audio_target);
    obs_source_update(data->audio_source, audio_settings);
    obs_data_release(audio_settings);
  }
  sync_audio_showing(data, obs_data_get_bool(settings, "capture_audio"));

  g_mutex_lock(&data->mutex);
  g_cond_broadcast(&data->cond);
  g_mutex_unlock(&data->mutex);
}

static void source_show(void *pointer) {
  capture_data_t *data = pointer;
  g_mutex_lock(&data->mutex);
  data->showing = TRUE;
  if (data->audio_source != NULL && data->capture_audio &&
      !data->audio_showing) {
    obs_source_inc_showing(data->audio_source);
    data->audio_showing = TRUE;
    obs_source_add_active_child(data->source, data->audio_source);
  }
  if (data->video_source != NULL && !data->video_showing) {
    obs_source_inc_showing(data->video_source);
    data->video_showing = TRUE;
    obs_source_add_active_child(data->source, data->video_source);
  }
  g_mutex_unlock(&data->mutex);
  start_tracker(data);
}

static void source_hide(void *pointer) {
  capture_data_t *data = pointer;
  stop_tracker(data);
  g_mutex_lock(&data->mutex);
  data->showing = FALSE;
  if (data->audio_source != NULL && data->audio_showing) {
    obs_source_remove_active_child(data->source, data->audio_source);
    obs_source_dec_showing(data->audio_source);
    data->audio_showing = FALSE;
  }
  if (data->video_source != NULL && data->video_showing) {
    obs_source_remove_active_child(data->source, data->video_source);
    obs_source_dec_showing(data->video_source);
    data->video_showing = FALSE;
  }
  g_mutex_unlock(&data->mutex);
}

static uint32_t source_width(void *pointer) {
  capture_data_t *data = pointer;
  g_mutex_lock(&data->mutex);
  obs_source_t *child = data->video_source;
  uint32_t width = child != NULL ? obs_source_get_width(child) : 0;
  g_mutex_unlock(&data->mutex);
  return width;
}

static uint32_t source_height(void *pointer) {
  capture_data_t *data = pointer;
  g_mutex_lock(&data->mutex);
  obs_source_t *child = data->video_source;
  uint32_t height = child != NULL ? obs_source_get_height(child) : 0;
  g_mutex_unlock(&data->mutex);
  return height;
}

static void source_render(void *pointer, gs_effect_t *effect) {
  UNUSED_PARAMETER(effect);
  capture_data_t *data = pointer;
  g_mutex_lock(&data->mutex);
  obs_source_t *child = data->video_source;
  if (child != NULL)
    obs_source_video_render(child);
  g_mutex_unlock(&data->mutex);
}

static bool source_audio_render(void *data, uint64_t *ts_out,
                                struct obs_source_audio_mix *audio_output,
                                uint32_t mixers, size_t channels,
                                size_t sample_rate) {
  UNUSED_PARAMETER(mixers);
  UNUSED_PARAMETER(channels);
  UNUSED_PARAMETER(sample_rate);
  capture_data_t *capture = data;

  g_mutex_lock(&capture->mutex);
  obs_source_t *audio = capture->audio_source;
  bool success = false;
  if (capture->capture_audio && audio != NULL &&
      !obs_source_audio_pending(audio)) {
    const uint64_t ts = obs_source_get_audio_timestamp(audio);
    if (ts != 0) {
      struct obs_source_audio_mix child_audio;
      obs_source_get_audio_mix(audio, &child_audio);
      /* libobs never copies audio_data back: the samples must land in
       * the caller's buffers, not just have their pointers swapped. */
      for (size_t mix = 0; mix < MAX_AUDIO_MIXES; mix++) {
        if ((mixers & (1u << mix)) == 0)
          continue;
        for (size_t ch = 0; ch < channels; ch++) {
          float *dst = audio_output->output[mix].data[ch];
          float *src = child_audio.output[mix].data[ch];
          if (dst != NULL && src != NULL)
            memcpy(dst, src, sizeof(float) * AUDIO_OUTPUT_FRAMES);
        }
      }
      if (!capture->audio_logged) {
        float peak = 0.0f;
        for (size_t ch = 0; ch < channels; ch++) {
          float *samples = audio_output->output[0].data[ch];
          if (samples != NULL) {
            for (size_t f = 0; f < AUDIO_OUTPUT_FRAMES; f++) {
              float a = samples[f] < 0 ? -samples[f] : samples[f];
              if (a > peak)
                peak = a;
            }
          }
        }
        if (peak > 0.0001f) {
          capture->audio_logged = TRUE;
          blog(LOG_INFO, "[niri-application-capture] audio flowing: %s",
               obs_source_get_name(capture->source));
        }
      }
      *ts_out = ts;
      success = true;
    }
  }
  g_mutex_unlock(&capture->mutex);
  return success;
}

/* ------------------------------------------------------------------ */
/* Audio-only application capture                                   */

typedef struct {
  obs_source_t *source;
  obs_source_t *audio_source;
  obs_data_t *settings;
  GMutex mutex;
  gboolean showing;
  gboolean audio_logged;
} audio_capture_data_t;

static const char *audio_source_name(void *unused) {
  UNUSED_PARAMETER(unused);
  return "Captura de audio de aplicación";
}

static void *audio_source_create(obs_data_t *settings, obs_source_t *source) {
  audio_capture_data_t *data = g_new0(audio_capture_data_t, 1);
  data->source = source;
  data->settings = settings;
  obs_data_addref(settings);
  g_mutex_init(&data->mutex);

  obs_data_t *child_settings = obs_data_create();
  obs_data_set_string(child_settings, "TargetName",
                      obs_data_get_string(settings, "TargetName"));
  data->audio_source = obs_source_create_private(
      "pipewire_audio_application_capture", NULL, child_settings);
  obs_data_release(child_settings);
  if (data->audio_source == NULL) {
    blog(LOG_WARNING,
         "[niri-application-capture] Application audio capture unavailable "
         "(obs-pipewire-audio-capture plugin missing?)");
  }
  return data;
}

static void audio_source_destroy(void *pointer) {
  audio_capture_data_t *data = pointer;
  if (data->audio_source != NULL) {
    if (data->showing) {
      obs_source_remove_active_child(data->source, data->audio_source);
      obs_source_dec_showing(data->audio_source);
    }
    obs_source_release(data->audio_source);
  }
  obs_data_release(data->settings);
  g_mutex_clear(&data->mutex);
  g_free(data);
}

static void audio_source_defaults(obs_data_t *settings) {
  obs_data_set_default_string(settings, "TargetName", "");
}

/* Fill the target list with the process names of apps that have an
 * audio output stream right now, from a pw-dump snapshot. Stream nodes
 * often lack application.process.binary (e.g. Java/Minecraft), which
 * lives on their Client object, so streams are joined with clients by
 * client.id. The saved selection is kept as an item even when that app
 * is not running right now. */
static void populate_audio_apps(obs_property_t *list, const char *current) {
  GHashTable *seen =
      g_hash_table_new_full(g_str_hash, g_str_equal, g_free, NULL);
  if (current != NULL && current[0] != '\0') {
    obs_property_list_add_string(list, current, current);
    g_hash_table_add(seen, g_strdup(current));
  }

  GError *error = NULL;
  GSubprocess *proc = g_subprocess_new(G_SUBPROCESS_FLAGS_STDOUT_PIPE |
                                           G_SUBPROCESS_FLAGS_STDERR_SILENCE,
                                       &error, "pw-dump", NULL);
  gchar *out = NULL;
  JsonParser *parser = NULL;
  JsonArray *nodes = NULL;
  if (proc != NULL &&
      g_subprocess_communicate_utf8(proc, NULL, NULL, &out, NULL, &error)) {
    parser = json_parser_new();
    if (json_parser_load_from_data(parser, out, -1, &error)) {
      JsonNode *root = json_parser_get_root(parser);
      nodes = root != NULL ? json_node_get_array(root) : NULL;
    }
  }

  if (nodes != NULL) {
    GHashTable *clients = g_hash_table_new_full(g_direct_hash,
                                                g_direct_equal, NULL, g_free);
    for (guint i = 0; i < json_array_get_length(nodes); i++) {
      JsonObject *obj = json_array_get_object_element(nodes, i);
      const gchar *type =
          obj != NULL ? json_object_get_string_member(obj, "type") : NULL;
      if (type == NULL || strcmp(type, "PipeWire:Interface:Client") != 0)
        continue;
      JsonObject *info = json_object_get_object_member(obj, "info");
      JsonObject *props =
          info != NULL ? json_object_get_object_member(info, "props") : NULL;
      const gchar *binary =
          props != NULL ? json_object_get_string_member(
                              props, "application.process.binary")
                        : NULL;
      if (binary != NULL && binary[0] != '\0') {
        gint64 cid = json_object_get_int_member(obj, "id");
        g_hash_table_insert(clients, GINT_TO_POINTER((gint)cid),
                            g_strdup(binary));
      }
    }

    for (guint i = 0; i < json_array_get_length(nodes); i++) {
      JsonObject *obj = json_array_get_object_element(nodes, i);
      const gchar *type =
          obj != NULL ? json_object_get_string_member(obj, "type") : NULL;
      if (type == NULL || strcmp(type, "PipeWire:Interface:Node") != 0)
        continue;
      JsonObject *info = json_object_get_object_member(obj, "info");
      JsonObject *props =
          info != NULL ? json_object_get_object_member(info, "props") : NULL;
      if (props == NULL)
        continue;
      const gchar *media_class =
          json_object_get_string_member(props, "media.class");
      if (media_class == NULL ||
          strcmp(media_class, "Stream/Output/Audio") != 0)
        continue;

      const gchar *candidate =
          json_object_get_string_member(props, "application.process.binary");
      if (candidate == NULL) {
        gint64 cid = json_object_get_int_member(props, "client.id");
        candidate = g_hash_table_lookup(clients, GINT_TO_POINTER((gint)cid));
      }
      if (candidate == NULL) {
        const gchar *node_name =
            json_object_get_string_member(props, "node.name");
        if (node_name != NULL && strchr(node_name, '.') == NULL)
          candidate = node_name;
      }
      if (candidate == NULL || candidate[0] == '\0' ||
          candidate[0] == '.')
        continue;
      if (!g_hash_table_contains(seen, candidate)) {
        obs_property_list_add_string(list, candidate, candidate);
        g_hash_table_add(seen, g_strdup(candidate));
      }
    }
    g_hash_table_destroy(clients);
  }

  if (parser != NULL)
    g_object_unref(parser);
  if (error != NULL)
    g_clear_error(&error);
  g_free(out);
  if (proc != NULL)
    g_object_unref(proc);
  g_hash_table_destroy(seen);
}

static obs_properties_t *audio_source_properties(void *pointer) {
  audio_capture_data_t *data = pointer;
  obs_properties_t *properties = obs_properties_create();
  obs_property_t *target = obs_properties_add_list(
      properties, "TargetName", "Aplicación", OBS_COMBO_TYPE_EDITABLE,
      OBS_COMBO_FORMAT_STRING);
  populate_audio_apps(target,
                      obs_data_get_string(data->settings, "TargetName"));
  obs_properties_add_text(
      properties, "audio_note",
      "Selecciona la app por su nombre de proceso (instalada o en marcha). "
      "Si la app está cerrada, la fuente queda muda y captura sola al abrirla. "
      "Ejemplos: «equibop» Discord, «java» Minecraft, «wine64-preloader» juegos Proton.",
      OBS_TEXT_INFO);
  return properties;
}

static void audio_source_update(void *pointer, obs_data_t *settings) {
  audio_capture_data_t *data = pointer;
  if (data->audio_source == NULL)
    return;
  obs_data_t *child_settings = obs_data_create();
  obs_data_set_string(child_settings, "TargetName",
                      obs_data_get_string(settings, "TargetName"));
  obs_source_update(data->audio_source, child_settings);
  obs_data_release(child_settings);
}

static void audio_source_show(void *pointer) {
  audio_capture_data_t *data = pointer;
  g_mutex_lock(&data->mutex);
  data->showing = TRUE;
  if (data->audio_source != NULL) {
    obs_source_inc_showing(data->audio_source);
    obs_source_add_active_child(data->source, data->audio_source);
  }
  g_mutex_unlock(&data->mutex);
}

static void audio_source_hide(void *pointer) {
  audio_capture_data_t *data = pointer;
  g_mutex_lock(&data->mutex);
  data->showing = FALSE;
  if (data->audio_source != NULL) {
    obs_source_remove_active_child(data->source, data->audio_source);
    obs_source_dec_showing(data->audio_source);
  }
  g_mutex_unlock(&data->mutex);
}

static bool audio_source_audio_render(void *data, uint64_t *ts_out,
                                      struct obs_source_audio_mix *audio_output,
                                      uint32_t mixers, size_t channels,
                                      size_t sample_rate) {
  UNUSED_PARAMETER(mixers);
  UNUSED_PARAMETER(channels);
  UNUSED_PARAMETER(sample_rate);
  audio_capture_data_t *capture = data;
  g_mutex_lock(&capture->mutex);
  obs_source_t *audio = capture->audio_source;
  bool success = false;
  if (audio != NULL && !obs_source_audio_pending(audio)) {
    const uint64_t ts = obs_source_get_audio_timestamp(audio);
    if (ts != 0) {
      struct obs_source_audio_mix child_audio;
      obs_source_get_audio_mix(audio, &child_audio);
      for (size_t mix = 0; mix < MAX_AUDIO_MIXES; mix++) {
        if ((mixers & (1u << mix)) == 0)
          continue;
        for (size_t ch = 0; ch < channels; ch++) {
          float *dst = audio_output->output[mix].data[ch];
          float *src = child_audio.output[mix].data[ch];
          if (dst != NULL && src != NULL)
            memcpy(dst, src, sizeof(float) * AUDIO_OUTPUT_FRAMES);
        }
      }
      if (!capture->audio_logged) {
        float peak = 0.0f;
        for (size_t ch = 0; ch < channels; ch++) {
          float *samples = audio_output->output[0].data[ch];
          if (samples != NULL) {
            for (size_t f = 0; f < AUDIO_OUTPUT_FRAMES; f++) {
              float a = samples[f] < 0 ? -samples[f] : samples[f];
              if (a > peak)
                peak = a;
            }
          }
        }
        if (peak > 0.0001f) {
          capture->audio_logged = TRUE;
          blog(LOG_INFO, "[niri-application-capture] audio flowing: %s",
               obs_source_get_name(capture->source));
        }
      }
      *ts_out = ts;
      success = true;
    }
  }
  g_mutex_unlock(&capture->mutex);
  return success;
}

bool obs_module_load(void) {
  pw_init(NULL, NULL);
  static struct obs_source_info source_info = {
      .id = "niri-window-capture-source",
      .type = OBS_SOURCE_TYPE_INPUT,
      /* AUDIO without COMPOSITE: libobs rejects that combination, and
       * the mixer only lists AUDIO sources. audio_render forwards the
       * child mix. */
      .output_flags = OBS_SOURCE_VIDEO | OBS_SOURCE_AUDIO |
                      OBS_SOURCE_CUSTOM_DRAW | OBS_SOURCE_DO_NOT_DUPLICATE,
      .get_name = source_name,
      .create = source_create,
      .destroy = source_destroy,
      .get_defaults = source_defaults,
      .get_properties = source_properties,
      .update = source_update,
      .show = source_show,
      .hide = source_hide,
      .get_width = source_width,
      .get_height = source_height,
      .video_render = source_render,
      .audio_render = source_audio_render,
      .icon_type = OBS_ICON_TYPE_WINDOW_CAPTURE,
  };
  obs_register_source(&source_info);

  static struct obs_source_info audio_info = {
      .id = "niri-audio-capture-source",
      .type = OBS_SOURCE_TYPE_INPUT,
      .output_flags = OBS_SOURCE_AUDIO | OBS_SOURCE_DO_NOT_DUPLICATE,
      .get_name = audio_source_name,
      .create = audio_source_create,
      .destroy = audio_source_destroy,
      .get_defaults = audio_source_defaults,
      .get_properties = audio_source_properties,
      .update = audio_source_update,
      .show = audio_source_show,
      .hide = audio_source_hide,
      .audio_render = audio_source_audio_render,
      .icon_type = OBS_ICON_TYPE_WINDOW_CAPTURE,
  };
  obs_register_source(&audio_info);
  blog(LOG_INFO, "[niri-application-capture] Plugin loaded");
  return true;
}

/* Exported by libobs without a public header declaration; toggles
 * OBS_SOURCE_CAP_DISABLED on a source type, which removes it from the
 * Add Source dialog (the type stays registered and creatable privately). */
extern void obs_enable_source_type(const char *name, bool enable);

void obs_module_post_load(void) {
  /* Keep the Add Source list simple: only "Captura de juego" is offered
   * for capture. Existing scene sources of these types keep working;
   * they just cannot be added again from the dialog. Our own audio and
   * video children are created privately and are unaffected. */
  static const char *hidden_types[] = {
      "pipewire-screen-capture-source",
      "pipewire-window-capture-source",
      "pipewire-desktop-capture-source",
      "pipewire-camera-source",
      "pipewire-video-source",
      "pipewire_audio_input_capture",
      "pipewire_audio_output_capture",
      "pipewire_audio_application_capture",
      "pulse_input_capture",
      "pulse_output_capture",
  };
  for (size_t i = 0; i < sizeof(hidden_types) / sizeof(hidden_types[0]); i++)
    obs_enable_source_type(hidden_types[i], false);
}

MODULE_EXPORT const char *obs_module_description(void) {
  return "Application capture (video + audio) through niri ScreenCast";
}
