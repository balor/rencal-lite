#pragma once

#ifdef __cplusplus
extern "C" {
#endif

typedef struct RencalBridge RencalBridge;

// Creates a bridge backed by caldir-core.
// Pass NULL for default paths (~/.config/caldir/config.toml and ~/.config/rencal/config.toml).
RencalBridge *rencal_bridge_init(
    const char *caldir_config_path,
    const char *rencal_config_path,
    const char *extra_provider_dir);

void rencal_bridge_destroy(RencalBridge *bridge);

// All query/mutation functions return a heap-allocated UTF-8 JSON envelope:
//   {"ok":true,"data":...}  or  {"ok":false,"error":"..."}
// Free the returned pointer with rencal_bridge_free_string().
char *rencal_bridge_get_snapshot(RencalBridge *bridge);

char *rencal_bridge_list_events(
    RencalBridge *bridge,
    const char *slugs_json,
    const char *start_iso,
    const char *end_iso);

// Fast visible-window pass: serves immediately from warm disk cache, or on cold start
// parses only priority `.ics` files (recurring + dates near the visible window) in parallel.
char *rencal_bridge_list_events_fast(
    RencalBridge *bridge,
    const char *slugs_json,
    const char *start_iso,
    const char *end_iso);

char *rencal_bridge_search_events(
    RencalBridge *bridge,
    const char *slugs_json,
    const char *query);

char *rencal_bridge_create_event(RencalBridge *bridge, const char *input_json);
char *rencal_bridge_update_event(RencalBridge *bridge, const char *input_json);
char *rencal_bridge_delete_event(
    RencalBridge *bridge,
    const char *calendar_slug,
    const char *event_id);
char *rencal_bridge_delete_event_scoped(
    RencalBridge *bridge,
    const char *calendar_slug,
    const char *event_id,
    const char *uid,
    const char *scope);
char *rencal_bridge_rsvp(
    RencalBridge *bridge,
    const char *calendar_slug,
    const char *event_id,
    const char *status);

char *rencal_bridge_sync(RencalBridge *bridge);
char *rencal_bridge_sync_calendars(RencalBridge *bridge, const char *slugs_json);
char *rencal_bridge_sync_force_deletes(RencalBridge *bridge, const char *slugs_json);
char *rencal_bridge_save_groups(RencalBridge *bridge, const char *groups_json);
char *rencal_bridge_set_time_format(RencalBridge *bridge, const char *time_format);
char *rencal_bridge_set_first_day_of_week(RencalBridge *bridge, const char *day);
char *rencal_bridge_set_default_view(RencalBridge *bridge, const char *view);
char *rencal_bridge_set_auto_sync(RencalBridge *bridge, int enabled);
char *rencal_bridge_set_show_week_numbers(RencalBridge *bridge, int enabled);
char *rencal_bridge_set_default_reminder(RencalBridge *bridge, int minutes);
char *rencal_bridge_create_local_calendar(
    RencalBridge *bridge,
    const char *name,
    const char *color);
char *rencal_bridge_rename_calendar(
    RencalBridge *bridge,
    const char *slug,
    const char *new_name);
char *rencal_bridge_set_calendar_color(
    RencalBridge *bridge,
    const char *slug,
    const char *color);
char *rencal_bridge_delete_calendar(RencalBridge *bridge, const char *slug);
char *rencal_bridge_set_default_calendar(RencalBridge *bridge, const char *slug);
char *rencal_bridge_delete_account(
    RencalBridge *bridge,
    const char *provider,
    const char *account);
char *rencal_bridge_connect_provider(RencalBridge *bridge, const char *input_json);
char *rencal_bridge_preview_ics(RencalBridge *bridge, const char *path);
char *rencal_bridge_import_ics(
    RencalBridge *bridge,
    const char *path,
    const char *calendar_slug);

void rencal_bridge_invalidate_cache(RencalBridge *bridge, const char *calendar_slug);
void rencal_bridge_free_string(char *ptr);

#ifdef __cplusplus
}
#endif
