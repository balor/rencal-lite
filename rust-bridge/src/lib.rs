mod cache;

use cache::PersistentEventCache;
use caldir_core::{
    Caldir, Calendar, CalendarConfig, Connection, DateRange, Event, EventChange, EventInstanceId,
    EventTime, ParticipationStatus, ProviderRegistry, Remote, Status, TimeFormat, expand_in_range,
};
use chrono::{DateTime, Local, NaiveDate, NaiveDateTime, TimeZone, Timelike, Utc};
use futures_util::{StreamExt, stream};
use parking_lot::RwLock;
use rayon::prelude::*;
use serde::{Deserialize, Serialize};
use std::collections::{BTreeMap, HashMap};
use std::ffi::{CStr, CString, c_char};
use std::path::{Path, PathBuf};
use std::sync::Arc;
use std::time::Instant;

const SYNC_CONCURRENCY: usize = 16;
const MASS_DELETE_THRESHOLD: u32 = 10;

pub struct RencalBridge {
    caldir: RwLock<Caldir>,
    rencal_config_path: PathBuf,
    cache: Arc<PersistentEventCache>,
    rt: tokio::runtime::Runtime,
}

#[derive(Serialize)]
struct Envelope<T: Serialize> {
    ok: bool,
    #[serde(skip_serializing_if = "Option::is_none")]
    data: Option<T>,
    #[serde(skip_serializing_if = "Option::is_none")]
    error: Option<String>,
}

fn ok_json<T: Serialize>(data: T) -> *mut c_char {
    let s = serde_json::to_string(&Envelope {
        ok: true,
        data: Some(data),
        error: None,
    })
    .unwrap_or_else(|e| format!(r#"{{"ok":false,"error":"serialize failed: {e}"}}"#));
    CString::new(s)
        .unwrap_or_else(|_| CString::new(r#"{"ok":false,"error":"nul byte in json"}"#).unwrap())
        .into_raw()
}

fn err_json(msg: impl Into<String>) -> *mut c_char {
    let s = serde_json::to_string(&Envelope::<()> {
        ok: false,
        data: None,
        error: Some(msg.into()),
    })
    .unwrap_or_else(|_| r#"{"ok":false,"error":"unknown error"}"#.to_string());
    CString::new(s)
        .unwrap_or_else(|_| CString::new(r#"{"ok":false,"error":"unknown error"}"#).unwrap())
        .into_raw()
}

fn cstr_opt(ptr: *const c_char) -> Option<String> {
    if ptr.is_null() {
        return None;
    }
    unsafe { CStr::from_ptr(ptr) }
        .to_str()
        .ok()
        .map(str::to_owned)
        .filter(|s| !s.is_empty())
}

#[derive(Serialize)]
struct CalendarDto {
    slug: String,
    name: String,
    color: String,
    provider: Option<String>,
    account: Option<String>,
    email: Option<String>,
    read_only: bool,
}

#[derive(Serialize)]
struct SnapshotDto {
    calendars: Vec<CalendarDto>,
    calendar_dir: String,
    time_format: String,
    default_calendar: Option<String>,
    first_day_of_week: String,
    default_view: String,
    auto_sync_enabled: bool,
    show_week_numbers: bool,
    groups: BTreeMap<String, Vec<String>>,
    viewer_tzid: String,
}

#[derive(Serialize)]
struct AttendeeDto {
    name: Option<String>,
    email: String,
    status: Option<String>,
}

#[derive(Serialize)]
struct EventDto {
    key: String,
    id: String,
    uid: String,
    calendar_slug: String,
    summary: String,
    description: String,
    location: String,
    url: String,
    conference_url: String,
    is_all_day: bool,
    start_date: String,
    end_date: String,
    start_minutes: i32,
    end_minutes: i32,
    start_ms: i64,
    end_ms: i64,
    start_time_label: String,
    end_time_label: String,
    color: String,
    read_only: bool,
    is_recurring: bool,
    rsvp: String,
    organizer_name: String,
    organizer_email: String,
    attendees: Vec<AttendeeDto>,
    reminders: Vec<i32>,
}

#[derive(Deserialize)]
struct CreateOrUpdateEventInput {
    id: Option<String>,
    calendar_slug: String,
    new_calendar_slug: Option<String>,
    summary: String,
    description: Option<String>,
    location: Option<String>,
    url: Option<String>,
    is_all_day: bool,
    start_date: String,
    end_date: String,
    start_minutes: i32,
    end_minutes: i32,
}

#[derive(Serialize)]
struct SyncFailureDto {
    calendar_slug: Option<String>,
    message: String,
}

#[derive(Serialize)]
struct SyncResultDto {
    synced_calendars: usize,
    changed_calendars: usize,
    failures: Vec<SyncFailureDto>,
}

const DEFAULT_COLORS: &[&str] = &[
    "#7986cb", "#33b679", "#8e24aa", "#e67c73", "#f6bf26", "#f4511e", "#039be5", "#0b8043",
];

fn fallback_color(slug: &str) -> String {
    let hash = slug
        .bytes()
        .fold(0usize, |acc, b| acc.wrapping_mul(31).wrapping_add(b as usize));
    DEFAULT_COLORS[hash % DEFAULT_COLORS.len()].to_string()
}

fn default_rencal_config_path() -> PathBuf {
    dirs::config_dir()
        .unwrap_or_else(|| PathBuf::from("."))
        .join("rencal")
        .join("config.toml")
}

fn load_rencal_table(path: &Path) -> toml::Table {
    std::fs::read_to_string(path)
        .ok()
        .and_then(|s| toml::from_str::<toml::Table>(&s).ok())
        .unwrap_or_default()
}

fn save_rencal_table(path: &Path, table: &toml::Table) -> Result<(), String> {
    if let Some(parent) = path.parent() {
        std::fs::create_dir_all(parent).map_err(|e| format!("create config dir: {e}"))?;
    }
    let content = toml::to_string_pretty(table).map_err(|e| format!("serialize config: {e}"))?;
    std::fs::write(path, content).map_err(|e| format!("write config: {e}"))
}

fn read_groups_from_table(table: &toml::Table) -> BTreeMap<String, Vec<String>> {
    let mut out = BTreeMap::new();
    if let Some(toml::Value::Table(groups)) = table.get("groups") {
        for (name, val) in groups {
            if let toml::Value::Array(arr) = val {
                let slugs: Vec<String> = arr
                    .iter()
                    .filter_map(|v| v.as_str().map(str::to_owned))
                    .collect();
                out.insert(name.clone(), slugs);
            }
        }
    }
    out
}

fn event_time_to_local(et: &EventTime) -> (NaiveDate, i32, i64) {
    match et {
        EventTime::Date(d) => {
            let dt = Local
                .from_local_datetime(&d.and_hms_opt(0, 0, 0).unwrap())
                .earliest()
                .map(|t| t.timestamp_millis())
                .unwrap_or(0);
            (*d, 0, dt)
        }
        EventTime::DateTimeFloating(ndt) => {
            let mins = (ndt.hour() * 60 + ndt.minute()) as i32;
            let ms = Local
                .from_local_datetime(ndt)
                .earliest()
                .map(|t| t.timestamp_millis())
                .unwrap_or(0);
            (ndt.date(), mins, ms)
        }
        EventTime::DateTimeUtc(utc) => {
            let local = utc.with_timezone(&Local);
            let mins = (local.hour() * 60 + local.minute()) as i32;
            (local.date_naive(), mins, utc.timestamp_millis())
        }
        EventTime::DateTimeZoned { .. } => {
            let utc = et.to_utc();
            let local = utc.with_timezone(&Local);
            let mins = (local.hour() * 60 + local.minute()) as i32;
            (local.date_naive(), mins, utc.timestamp_millis())
        }
    }
}

fn format_minutes(mins: i32, use_24h: bool) -> String {
    let clamped = mins.clamp(0, 23 * 60 + 59);
    let h = clamped / 60;
    let m = clamped % 60;
    if use_24h {
        format!("{h:02}:{m:02}")
    } else {
        let suffix = if h >= 12 { "PM" } else { "AM" };
        let h12 = match h % 12 {
            0 => 12,
            n => n,
        };
        if m == 0 {
            format!("{h12} {suffix}")
        } else {
            format!("{h12}:{m:02} {suffix}")
        }
    }
}

fn extract_conference_url(e: &Event) -> String {
    for prop in [
        "X-GOOGLE-CONFERENCE",
        "X-OUTLOOK-CONFERENCE",
        "X-PM-CONFERENCE-URL",
    ] {
        if let Some(url) = e.x_property(prop) {
            let trimmed = url.trim();
            if !trimmed.is_empty() {
                return trimmed.to_string();
            }
        }
    }
    if let Some(url) = &e.url
        && (url.contains("meet.google.com")
            || url.contains("zoom.us")
            || url.contains("teams.microsoft.com"))
    {
        return url.clone();
    }
    String::new()
}

fn to_event_dto(
    e: &Event,
    slug: &str,
    cal_color: &str,
    cal_email: Option<&str>,
    read_only: bool,
    is_recurring: bool,
    use_24h: bool,
) -> EventDto {
    let id = e.event_instance_id().to_string();
    let is_all_day = matches!(e.start, EventTime::Date(_));
    let (start_date, start_minutes, start_ms) = event_time_to_local(&e.start);

    let (end_date, end_minutes, end_ms) = match &e.end {
        Some(end) => {
            let (d, m, ms) = event_time_to_local(end);
            if is_all_day {
                // RFC 5545 all-day DTEND is exclusive; convert to inclusive display date.
                let inclusive = d.pred_opt().unwrap_or(d).max(start_date);
                (inclusive, 24 * 60, ms)
            } else if m == 0 && d > start_date {
                let inclusive = d.pred_opt().unwrap_or(d).max(start_date);
                (inclusive, 24 * 60, ms)
            } else {
                (d, m, ms)
            }
        }
        None => {
            if is_all_day {
                (start_date, 24 * 60, start_ms + 86_400_000)
            } else {
                let end_m = (start_minutes + 60).min(24 * 60);
                (start_date, end_m, start_ms + 3_600_000)
            }
        }
    };

    let attendees = e
        .attendees
        .iter()
        .map(|a| AttendeeDto {
            name: a.name.clone(),
            email: a.email.clone(),
            status: a.status.map(|s| match s {
                ParticipationStatus::Accepted => "accepted".to_string(),
                ParticipationStatus::Declined => "declined".to_string(),
                ParticipationStatus::Tentative => "tentative".to_string(),
                ParticipationStatus::NeedsAction => "needs-action".to_string(),
            }),
        })
        .collect();

    let rsvp = cal_email
        .map(str::to_lowercase)
        .and_then(|email| {
            e.attendees
                .iter()
                .find(|a| a.email.to_lowercase() == email)
                .and_then(|a| a.status)
        })
        .map(|s| match s {
            ParticipationStatus::Accepted => "accepted".to_string(),
            ParticipationStatus::Declined => "declined".to_string(),
            ParticipationStatus::Tentative => "tentative".to_string(),
            ParticipationStatus::NeedsAction => "needs-action".to_string(),
        })
        .unwrap_or_default();

    let (organizer_name, organizer_email) = e
        .organizer
        .as_ref()
        .map(|o| (o.name.clone().unwrap_or_default(), o.email.clone()))
        .unwrap_or_default();

    EventDto {
        key: format!("{slug}:{id}"),
        id,
        uid: e.uid.as_str().to_string(),
        calendar_slug: slug.to_string(),
        summary: e.summary.clone().unwrap_or_default(),
        description: e.description.clone().unwrap_or_default(),
        location: e.location.clone().unwrap_or_default(),
        url: e.url.clone().unwrap_or_default(),
        conference_url: extract_conference_url(e),
        is_all_day,
        start_date: start_date.format("%Y-%m-%d").to_string(),
        end_date: end_date.format("%Y-%m-%d").to_string(),
        start_minutes,
        end_minutes,
        start_ms,
        end_ms,
        start_time_label: if is_all_day {
            String::new()
        } else {
            format_minutes(start_minutes, use_24h)
        },
        end_time_label: if is_all_day {
            String::new()
        } else {
            format_minutes(end_minutes, use_24h)
        },
        color: cal_color.to_string(),
        read_only,
        is_recurring,
        rsvp,
        organizer_name,
        organizer_email,
        attendees,
        reminders: e
            .reminders
            .iter()
            .map(|r| r.minutes_before_start as i32)
            .collect(),
    }
}

fn build_event_times(input: &CreateOrUpdateEventInput) -> Result<(EventTime, EventTime), String> {
    let start_d = NaiveDate::parse_from_str(&input.start_date, "%Y-%m-%d")
        .map_err(|e| format!("invalid start_date: {e}"))?;
    let end_d = NaiveDate::parse_from_str(&input.end_date, "%Y-%m-%d")
        .map_err(|e| format!("invalid end_date: {e}"))?;

    if input.is_all_day {
        let exclusive_end = end_d.max(start_d).succ_opt().unwrap_or(end_d);
        return Ok((EventTime::Date(start_d), EventTime::Date(exclusive_end)));
    }

    let tzid = iana_time_zone::get_timezone().unwrap_or_else(|_| "UTC".to_string());
    let start_h = (input.start_minutes.clamp(0, 1439) / 60) as u32;
    let start_m = (input.start_minutes.clamp(0, 1439) % 60) as u32;
    let end_h = (input.end_minutes.clamp(0, 1439) / 60) as u32;
    let end_m = (input.end_minutes.clamp(0, 1439) % 60) as u32;

    let start_ndt = NaiveDateTime::new(
        start_d,
        chrono::NaiveTime::from_hms_opt(start_h, start_m, 0).unwrap(),
    );
    let mut end_ndt = NaiveDateTime::new(
        end_d.max(start_d),
        chrono::NaiveTime::from_hms_opt(end_h, end_m, 0).unwrap(),
    );
    if end_ndt <= start_ndt {
        end_ndt = start_ndt + chrono::Duration::minutes(30);
    }

    if caldir_core::Tz::get(&tzid).is_some() {
        Ok((
            EventTime::DateTimeZoned {
                datetime: start_ndt,
                tzid: tzid.clone(),
            },
            EventTime::DateTimeZoned {
                datetime: end_ndt,
                tzid,
            },
        ))
    } else {
        Ok((
            EventTime::DateTimeFloating(start_ndt),
            EventTime::DateTimeFloating(end_ndt),
        ))
    }
}

struct FastCalInfo {
    slug: String,
    config: Option<CalendarConfig>,
}

/// Reads calendar directories and `.caldir/config.toml` directly without invoking
/// `Calendar::load` (which parses all `.caldir/state/bases/*.ics` sync-base files).
fn list_calendar_configs_fast(data_dir: &Path) -> Vec<FastCalInfo> {
    let Ok(entries) = std::fs::read_dir(data_dir) else {
        return Vec::new();
    };
    let mut out = Vec::new();
    for entry in entries.flatten() {
        let path = entry.path();
        let Some(name) = entry.file_name().to_str().map(str::to_owned) else {
            continue;
        };
        if name.starts_with('.') || !path.is_dir() {
            continue;
        }
        let cfg_path = path.join(".caldir").join("config.toml");
        let config = CalendarConfig::load_optional(&cfg_path).ok().flatten();
        out.push(FastCalInfo { slug: name, config });
    }
    out.sort_by(|a, b| a.slug.cmp(&b.slug));
    out
}

impl RencalBridge {
    fn calendar_dirs_for(&self, slugs: &[String]) -> Vec<(String, PathBuf)> {
        let data_dir = self.caldir.read().config().data_dir();
        let mut out = Vec::with_capacity(slugs.len());
        for slug in slugs {
            let path = data_dir.join(slug);
            if path.is_dir() {
                out.push((slug.clone(), path));
            }
        }
        out
    }

    fn calendar_meta_map(&self) -> HashMap<String, (String, bool, Option<String>)> {
        let data_dir = self.caldir.read().config().data_dir();
        let mut map = HashMap::new();
        for cal in list_calendar_configs_fast(&data_dir) {
            let color = cal
                .config
                .as_ref()
                .and_then(|c| c.color())
                .map(str::to_owned)
                .unwrap_or_else(|| fallback_color(&cal.slug));
            let read_only = cal
                .config
                .as_ref()
                .and_then(|c| c.read_only())
                == Some(true);
            let email = cal
                .config
                .as_ref()
                .and_then(|c| c.remote_config())
                .and_then(|r| r.account_email())
                .map(str::to_owned);
            map.insert(cal.slug, (color, read_only, email));
        }
        map
    }

    fn expand_events_parallel(
        &self,
        slugs: &[String],
        events_by_slug: &HashMap<String, Arc<Vec<Event>>>,
        range_start: DateTime<Utc>,
        range_end: DateTime<Utc>,
    ) -> Vec<EventDto> {
        let use_24h = matches!(self.caldir.read().config().time_format(), TimeFormat::H24);
        let meta = self.calendar_meta_map();

        let mut out: Vec<EventDto> = slugs
            .par_iter()
            .flat_map(|slug| {
                let Some(parsed) = events_by_slug.get(slug) else {
                    return Vec::new();
                };
                let (color, read_only, cal_email) = meta
                    .get(slug)
                    .cloned()
                    .unwrap_or_else(|| (fallback_color(slug), false, None));

                let recurring_uids: HashMap<&str, bool> = parsed
                    .iter()
                    .filter(|e| e.recurrence.is_some())
                    .map(|e| (e.uid.as_str(), true))
                    .collect();

                let mut cal_out = Vec::new();
                for ev in expand_in_range(parsed.iter().cloned(), range_start, range_end) {
                    if ev.status == Status::Cancelled {
                        continue;
                    }
                    let is_rec = ev.recurrence.is_some()
                        || ev.recurrence_id.is_some()
                        || recurring_uids.contains_key(ev.uid.as_str());
                    cal_out.push(to_event_dto(
                        &ev,
                        slug,
                        &color,
                        cal_email.as_deref(),
                        read_only,
                        is_rec,
                        use_24h,
                    ));
                }
                cal_out
            })
            .collect();

        out.sort_by_key(|e| (e.start_ms, !e.is_all_day, e.summary.clone()));
        out
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn rencal_bridge_init(
    caldir_config_path: *const c_char,
    rencal_config_path: *const c_char,
    extra_provider_dir: *const c_char,
) -> *mut RencalBridge {
    let custom_caldir = cstr_opt(caldir_config_path);
    let isolated = custom_caldir.is_some();
    let caldir_res = match custom_caldir {
        Some(path) => Caldir::load_from(PathBuf::from(path)),
        None => Caldir::load(),
    };

    let Ok(mut caldir) = caldir_res else {
        return std::ptr::null_mut();
    };

    let mut providers = ProviderRegistry::from_system_path();
    if let Some(dir) = cstr_opt(extra_provider_dir) {
        providers.add_from_dir(Path::new(&dir));
    }
    caldir.set_providers(providers);

    let rencal_path = cstr_opt(rencal_config_path)
        .map(PathBuf::from)
        .unwrap_or_else(default_rencal_config_path);

    let cache_path = PersistentEventCache::resolve_cache_path(
        &caldir.config().data_dir(),
        &rencal_path,
        isolated,
    );

    let workers = std::thread::available_parallelism()
        .map(|n| n.get().clamp(4, 16))
        .unwrap_or(8);
    let Ok(rt) = tokio::runtime::Builder::new_multi_thread()
        .enable_all()
        .worker_threads(workers)
        .build()
    else {
        return std::ptr::null_mut();
    };

    Box::into_raw(Box::new(RencalBridge {
        caldir: RwLock::new(caldir),
        rencal_config_path: rencal_path,
        cache: Arc::new(PersistentEventCache::new(cache_path)),
        rt,
    }))
}

#[unsafe(no_mangle)]
pub extern "C" fn rencal_bridge_destroy(bridge: *mut RencalBridge) {
    if !bridge.is_null() {
        unsafe {
            drop(Box::from_raw(bridge));
        }
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn rencal_bridge_get_snapshot(bridge: *mut RencalBridge) -> *mut c_char {
    if bridge.is_null() {
        return err_json("bridge not initialized");
    }
    let bridge = unsafe { &*bridge };
    let guard = bridge.caldir.read();
    let cfg = guard.config();
    let data_dir = cfg.data_dir();

    let mut calendars = Vec::new();
    for cal in list_calendar_configs_fast(&data_dir) {
        let name = cal
            .config
            .as_ref()
            .and_then(|c| c.name())
            .map(str::to_owned)
            .unwrap_or_else(|| cal.slug.clone());
        let color = cal
            .config
            .as_ref()
            .and_then(|c| c.color())
            .map(str::to_owned)
            .unwrap_or_else(|| fallback_color(&cal.slug));
        let remote = cal.config.as_ref().and_then(|c| c.remote_config());
        let provider = remote.map(|r| r.provider_slug().to_string());
        let account = remote.and_then(|r| r.account_identifier().map(str::to_owned));
        let email = remote.and_then(|r| r.account_email().map(str::to_owned));
        let read_only = cal
            .config
            .as_ref()
            .and_then(|c| c.read_only())
            == Some(true);

        calendars.push(CalendarDto {
            slug: cal.slug,
            name,
            color,
            provider,
            account,
            email,
            read_only,
        });
    }

    let time_format = match cfg.time_format() {
        TimeFormat::H24 => "24h".to_string(),
        TimeFormat::H12 => "12h".to_string(),
    };
    let calendar_dir = cfg.data_dir().to_string_lossy().to_string();
    let default_calendar = cfg.default_calendar_slug().map(str::to_owned);

    let rtable = load_rencal_table(&bridge.rencal_config_path);
    let first_day_of_week = rtable
        .get("first_day_of_week")
        .and_then(|v| v.as_str())
        .unwrap_or("monday")
        .to_string();
    let default_view = match rtable.get("default_view").and_then(|v| v.as_str()) {
        Some("month") => "month".to_string(),
        Some("day") => "day".to_string(),
        _ => "week".to_string(),
    };
    let auto_sync_enabled = rtable
        .get("auto_sync_enabled")
        .and_then(|v| v.as_bool())
        .unwrap_or(true);
    let show_week_numbers = rtable
        .get("show_week_numbers")
        .and_then(|v| v.as_bool())
        .unwrap_or(false);
    let groups = read_groups_from_table(&rtable);
    let viewer_tzid = iana_time_zone::get_timezone().unwrap_or_else(|_| "UTC".to_string());

    ok_json(SnapshotDto {
        calendars,
        calendar_dir,
        time_format,
        default_calendar,
        first_day_of_week,
        default_view,
        auto_sync_enabled,
        show_week_numbers,
        groups,
        viewer_tzid,
    })
}

#[unsafe(no_mangle)]
pub extern "C" fn rencal_bridge_list_events(
    bridge: *mut RencalBridge,
    slugs_json: *const c_char,
    start_iso: *const c_char,
    end_iso: *const c_char,
) -> *mut c_char {
    if bridge.is_null() {
        return err_json("bridge not initialized");
    }
    let bridge = unsafe { &*bridge };
    let Some(slugs_str) = cstr_opt(slugs_json) else {
        return err_json("missing slugs_json");
    };
    let Some(start_str) = cstr_opt(start_iso) else {
        return err_json("missing start_iso");
    };
    let Some(end_str) = cstr_opt(end_iso) else {
        return err_json("missing end_iso");
    };

    let slugs: Vec<String> = match serde_json::from_str(&slugs_str) {
        Ok(v) => v,
        Err(e) => return err_json(format!("invalid slugs_json: {e}")),
    };
    let range_start: DateTime<Utc> = match start_str.parse() {
        Ok(dt) => dt,
        Err(e) => return err_json(format!("invalid start_iso: {e}")),
    };
    let range_end: DateTime<Utc> = match end_str.parse() {
        Ok(dt) => dt,
        Err(e) => return err_json(format!("invalid end_iso: {e}")),
    };

    let cal_dirs = bridge.calendar_dirs_for(&slugs);
    let events_by_slug = bridge.cache.reconcile_and_get(&cal_dirs);
    let out = bridge.expand_events_parallel(&slugs, &events_by_slug, range_start, range_end);
    ok_json(out)
}

#[unsafe(no_mangle)]
pub extern "C" fn rencal_bridge_list_events_fast(
    bridge: *mut RencalBridge,
    slugs_json: *const c_char,
    start_iso: *const c_char,
    end_iso: *const c_char,
) -> *mut c_char {
    if bridge.is_null() {
        return err_json("bridge not initialized");
    }
    let bridge = unsafe { &*bridge };
    let Some(slugs_str) = cstr_opt(slugs_json) else {
        return err_json("missing slugs_json");
    };
    let Some(start_str) = cstr_opt(start_iso) else {
        return err_json("missing start_iso");
    };
    let Some(end_str) = cstr_opt(end_iso) else {
        return err_json("missing end_iso");
    };

    let slugs: Vec<String> = match serde_json::from_str(&slugs_str) {
        Ok(v) => v,
        Err(e) => return err_json(format!("invalid slugs_json: {e}")),
    };
    let range_start: DateTime<Utc> = match start_str.parse() {
        Ok(dt) => dt,
        Err(e) => return err_json(format!("invalid start_iso: {e}")),
    };
    let range_end: DateTime<Utc> = match end_str.parse() {
        Ok(dt) => dt,
        Err(e) => return err_json(format!("invalid end_iso: {e}")),
    };

    let cal_dirs = bridge.calendar_dirs_for(&slugs);
    let events_by_slug = bridge.cache.list_fast(
        &cal_dirs,
        range_start.date_naive(),
        range_end.date_naive(),
    );
    let out = bridge.expand_events_parallel(&slugs, &events_by_slug, range_start, range_end);
    ok_json(out)
}

#[unsafe(no_mangle)]
pub extern "C" fn rencal_bridge_search_events(
    bridge: *mut RencalBridge,
    slugs_json: *const c_char,
    query: *const c_char,
) -> *mut c_char {
    if bridge.is_null() {
        return err_json("bridge not initialized");
    }
    let bridge = unsafe { &*bridge };
    let Some(slugs_str) = cstr_opt(slugs_json) else {
        return err_json("missing slugs_json");
    };
    let query_str = cstr_opt(query).unwrap_or_default().to_lowercase();
    if query_str.trim().is_empty() {
        return ok_json(Vec::<EventDto>::new());
    }

    let slugs: Vec<String> = match serde_json::from_str(&slugs_str) {
        Ok(v) => v,
        Err(e) => return err_json(format!("invalid slugs_json: {e}")),
    };

    let use_24h = matches!(bridge.caldir.read().config().time_format(), TimeFormat::H24);
    let meta = bridge.calendar_meta_map();
    let now_ms = Utc::now().timestamp_millis();

    let cal_dirs = bridge.calendar_dirs_for(&slugs);
    let events_by_slug = bridge.cache.reconcile_and_get(&cal_dirs);

    let mut out: Vec<EventDto> = slugs
        .par_iter()
        .flat_map(|slug| {
            let Some(parsed) = events_by_slug.get(slug) else {
                return Vec::new();
            };
            let (color, read_only, cal_email) = meta
                .get(slug)
                .cloned()
                .unwrap_or_else(|| (fallback_color(slug), false, None));

            let mut hits = Vec::new();
            for ev in parsed.iter() {
                if ev.status == Status::Cancelled {
                    continue;
                }
                let summary_hit = ev
                    .summary
                    .as_deref()
                    .unwrap_or("")
                    .to_lowercase()
                    .contains(&query_str);
                let location_hit = ev
                    .location
                    .as_deref()
                    .unwrap_or("")
                    .to_lowercase()
                    .contains(&query_str);
                if summary_hit || location_hit {
                    let is_rec = ev.recurrence.is_some() || ev.recurrence_id.is_some();
                    hits.push(to_event_dto(
                        ev,
                        slug,
                        &color,
                        cal_email.as_deref(),
                        read_only,
                        is_rec,
                        use_24h,
                    ));
                }
            }
            hits
        })
        .collect();

    out.sort_by_key(|e| (e.start_ms - now_ms).unsigned_abs());
    out.truncate(100);
    ok_json(out)
}

#[unsafe(no_mangle)]
pub extern "C" fn rencal_bridge_create_event(
    bridge: *mut RencalBridge,
    input_json: *const c_char,
) -> *mut c_char {
    if bridge.is_null() {
        return err_json("bridge not initialized");
    }
    let bridge = unsafe { &*bridge };
    let Some(raw) = cstr_opt(input_json) else {
        return err_json("missing input_json");
    };
    let input: CreateOrUpdateEventInput = match serde_json::from_str(&raw) {
        Ok(v) => v,
        Err(e) => return err_json(format!("invalid input_json: {e}")),
    };

    let (start, end) = match build_event_times(&input) {
        Ok(v) => v,
        Err(e) => return err_json(e),
    };

    let calendar = match bridge.caldir.read().calendar(&input.calendar_slug) {
        Ok(c) => c,
        Err(e) => return err_json(format!("{e}")),
    };

    let mut event = Event::new(input.summary, start);
    event.end = Some(end);
    event.description = input.description.filter(|s| !s.is_empty());
    event.location = input.location.filter(|s| !s.is_empty());
    event.url = input.url.filter(|s| !s.is_empty());

    let created = match calendar.create_event(event) {
        Ok(c) => c,
        Err(e) => return err_json(format!("{e}")),
    };

    bridge.cache.mark_stale(Some(&input.calendar_slug));
    let use_24h = matches!(bridge.caldir.read().config().time_format(), TimeFormat::H24);
    let color = calendar
        .color()
        .map(str::to_owned)
        .unwrap_or_else(|| fallback_color(&input.calendar_slug));
    let cal_email = calendar.remote_email().map(str::to_owned);
    let dto = to_event_dto(
        created.event(),
        &input.calendar_slug,
        &color,
        cal_email.as_deref(),
        false,
        false,
        use_24h,
    );
    ok_json(dto)
}

#[unsafe(no_mangle)]
pub extern "C" fn rencal_bridge_update_event(
    bridge: *mut RencalBridge,
    input_json: *const c_char,
) -> *mut c_char {
    if bridge.is_null() {
        return err_json("bridge not initialized");
    }
    let bridge = unsafe { &*bridge };
    let Some(raw) = cstr_opt(input_json) else {
        return err_json("missing input_json");
    };
    let input: CreateOrUpdateEventInput = match serde_json::from_str(&raw) {
        Ok(v) => v,
        Err(e) => return err_json(format!("invalid input_json: {e}")),
    };
    let Some(event_id) = input.id.clone() else {
        return err_json("missing event id");
    };

    let (start, end) = match build_event_times(&input) {
        Ok(v) => v,
        Err(e) => return err_json(e),
    };

    let calendar = match bridge.caldir.read().calendar(&input.calendar_slug) {
        Ok(c) => c,
        Err(e) => return err_json(format!("{e}")),
    };

    let id = EventInstanceId::from(event_id.as_str());
    let moving = input
        .new_calendar_slug
        .as_ref()
        .is_some_and(|s| s != &input.calendar_slug);

    if id.recurrence_id().is_some() {
        if moving {
            return err_json("Cannot move a single recurring instance to another calendar");
        }
        let res = calendar.update_recurring_instance(&id, |event| {
            event.summary = Some(input.summary);
            event.description = input.description.filter(|s| !s.is_empty());
            event.location = input.location.filter(|s| !s.is_empty());
            event.url = input.url.filter(|s| !s.is_empty());
            event.start = start;
            event.end = Some(end);
        });
        if let Err(e) = res {
            return err_json(format!("{e}"));
        }
        bridge.cache.mark_stale(Some(&input.calendar_slug));
        return ok_json(true);
    }

    let mut existing = match calendar.event_by_instance_id(&id) {
        Ok(Some(ev)) => ev,
        Ok(None) => return err_json(format!("Event not found: {event_id}")),
        Err(e) => return err_json(format!("{e}")),
    };

    let mut updated = existing.event().clone();
    updated.summary = Some(input.summary);
    updated.description = input.description.filter(|s| !s.is_empty());
    updated.location = input.location.filter(|s| !s.is_empty());
    updated.url = input.url.filter(|s| !s.is_empty());
    updated.start = start;
    updated.end = Some(end);
    updated.last_modified = Some(Utc::now());
    updated.sequence += 1;

    if moving {
        let new_slug = input.new_calendar_slug.as_ref().unwrap();
        let target = match bridge.caldir.read().calendar(new_slug) {
            Ok(c) => c,
            Err(e) => return err_json(format!("{e}")),
        };
        let moved = updated.with_new_uid();
        if let Err(e) = target.create_event(moved) {
            return err_json(format!("{e}"));
        }
        if let Err(e) = existing.delete() {
            return err_json(format!("{e}"));
        }
        bridge.cache.mark_stale(Some(&input.calendar_slug));
        bridge.cache.mark_stale(Some(new_slug));
    } else {
        if let Err(e) = existing.update(updated) {
            return err_json(format!("{e}"));
        }
        bridge.cache.mark_stale(Some(&input.calendar_slug));
    }

    ok_json(true)
}

#[unsafe(no_mangle)]
pub extern "C" fn rencal_bridge_delete_event(
    bridge: *mut RencalBridge,
    calendar_slug: *const c_char,
    event_id: *const c_char,
) -> *mut c_char {
    if bridge.is_null() {
        return err_json("bridge not initialized");
    }
    let bridge = unsafe { &*bridge };
    let Some(slug) = cstr_opt(calendar_slug) else {
        return err_json("missing calendar_slug");
    };
    let Some(id_str) = cstr_opt(event_id) else {
        return err_json("missing event_id");
    };

    let calendar = match bridge.caldir.read().calendar(&slug) {
        Ok(c) => c,
        Err(e) => return err_json(format!("{e}")),
    };
    let instance_id = EventInstanceId::from(id_str.as_str());
    let res = if instance_id.recurrence_id().is_some() {
        calendar
            .delete_recurring_instance(&instance_id)
            .map_err(|e| format!("{e}"))
    } else {
        match calendar.event_by_instance_id(&instance_id) {
            Ok(Some(ev)) => ev.delete().map_err(|e| format!("{e}")),
            Ok(None) => Err(format!("Event not found: {id_str}")),
            Err(e) => Err(format!("{e}")),
        }
    };

    match res {
        Ok(()) => {
            bridge.cache.mark_stale(Some(&slug));
            ok_json(true)
        }
        Err(e) => err_json(e),
    }
}

fn extract_remote_params(
    remote_cfg: &caldir_core::RemoteConfig,
) -> caldir_core::RemoteConfigParams {
    let mut val = serde_json::to_value(remote_cfg).unwrap_or(serde_json::Value::Null);
    if let Some(obj) = val.as_object_mut() {
        obj.remove("provider");
    }
    serde_json::from_value(val).unwrap_or_default()
}

#[unsafe(no_mangle)]
pub extern "C" fn rencal_bridge_sync(bridge: *mut RencalBridge) -> *mut c_char {
    if bridge.is_null() {
        return err_json("bridge not initialized");
    }
    let bridge = unsafe { &*bridge };
    let profile = std::env::var_os("RENCAL_PROFILE").is_some();
    let total_t0 = Instant::now();

    // Fast metadata-only scan (<1ms) to discover remote calendars and resolve providers
    // without sequentially parsing 16MB+ of `.caldir/state/bases/*.ics` up front.
    let remote_specs: Vec<(String, PathBuf, Result<Remote, String>)> = {
        let guard = bridge.caldir.read();
        let data_dir = guard.config().data_dir();
        list_calendar_configs_fast(&data_dir)
            .into_iter()
            .filter_map(|cal| {
                let remote_cfg = cal.config.as_ref()?.remote_config()?.clone();
                let cal_path = data_dir.join(&cal.slug);
                let params = extract_remote_params(&remote_cfg);
                let remote_res = guard
                    .provider(remote_cfg.provider_slug())
                    .map(|p| Remote::new(p.clone(), params))
                    .map_err(|e| format!("{e}"));
                Some((cal.slug, cal_path, remote_res))
            })
            .collect()
    };

    let range = DateRange::default_sync_window();
    let cache = bridge.cache.clone();

    // True multi-threaded parallelism: each calendar loads its CalendarState on a blocking
    // thread, diffs against remote concurrently, and skips apply_incoming/outgoing when empty.
    let results: Vec<Result<bool, SyncFailureDto>> = bridge.rt.block_on(async {
        stream::iter(remote_specs)
            .map(|(slug, cal_path, remote_res)| {
                let range = range.clone();
                let cache = cache.clone();
                async move {
                    let handle = tokio::spawn(async move {
                        let t0 = Instant::now();
                        let remote = remote_res.map_err(|msg| SyncFailureDto {
                            calendar_slug: Some(slug.clone()),
                            message: msg,
                        })?;

                        let load_t0 = Instant::now();
                        let cal_slug = slug.clone();
                        let calendar = tokio::task::spawn_blocking(move || Calendar::load(&cal_path))
                            .await
                            .map_err(|e| SyncFailureDto {
                                calendar_slug: Some(cal_slug.clone()),
                                message: format!("sync task join failed: {e}"),
                            })?
                            .map_err(|e| SyncFailureDto {
                                calendar_slug: Some(cal_slug),
                                message: format!("{e}"),
                            })?;
                        let load_ms = load_t0.elapsed().as_millis();

                        let mut connection = Connection::new(calendar, remote);

                        let diff_t0 = Instant::now();
                        let diff = connection.diff(&range).await.map_err(|e| SyncFailureDto {
                            calendar_slug: Some(slug.clone()),
                            message: format!("{e}"),
                        })?;
                        let diff_ms = diff_t0.elapsed().as_millis();
                        let in_count = diff.incoming().len();
                        let out_count = diff.outgoing().len();

                        let mut changed = false;
                        let mut pull_ms = 0u128;
                        let mut push_ms = 0u128;

                        if in_count > 0 {
                            let pull_t0 = Instant::now();
                            let pull_res = tokio::task::block_in_place(|| {
                                connection.apply_incoming_diff(&diff)
                            });
                            pull_ms = pull_t0.elapsed().as_millis();
                            cache.mark_stale(Some(&slug));
                            changed = true;
                            pull_res.map_err(|e| SyncFailureDto {
                                calendar_slug: Some(slug.clone()),
                                message: format!("{e}"),
                            })?;
                        }

                        if !connection.read_only() && out_count > 0 {
                            let delete_count = diff
                                .outgoing()
                                .iter()
                                .filter(|c| matches!(c, EventChange::Delete(_)))
                                .count() as u32;
                            if delete_count < MASS_DELETE_THRESHOLD {
                                let push_t0 = Instant::now();
                                let push_res = connection.apply_outgoing_diff(&diff).await;
                                push_ms = push_t0.elapsed().as_millis();
                                cache.mark_stale(Some(&slug));
                                changed = true;
                                push_res.map_err(|e| SyncFailureDto {
                                    calendar_slug: Some(slug.clone()),
                                    message: format!("{e}"),
                                })?;
                            }
                        }

                        if profile {
                            eprintln!(
                                "[profile] sync {slug}: load={load_ms}ms diff={diff_ms}ms (in={in_count} out={out_count}) pull={pull_ms}ms push={push_ms}ms total={}ms",
                                t0.elapsed().as_millis()
                            );
                        }
                        Ok(changed)
                    });

                    match handle.await {
                        Ok(res) => res,
                        Err(e) => Err(SyncFailureDto {
                            calendar_slug: None,
                            message: format!("sync task panicked: {e}"),
                        }),
                    }
                }
            })
            .buffer_unordered(SYNC_CONCURRENCY)
            .collect()
            .await
    });

    let synced_calendars = results.iter().filter(|r| r.is_ok()).count();
    let changed_calendars = results
        .iter()
        .filter(|r| matches!(r, Ok(true)))
        .count();
    let failures: Vec<SyncFailureDto> = results.into_iter().filter_map(Result::err).collect();

    if profile {
        eprintln!(
            "[profile] sync ALL: total={}ms (calendars={synced_calendars} changed={changed_calendars} failures={})",
            total_t0.elapsed().as_millis(),
            failures.len()
        );
    }

    ok_json(SyncResultDto {
        synced_calendars,
        changed_calendars,
        failures,
    })
}

#[unsafe(no_mangle)]
pub extern "C" fn rencal_bridge_save_groups(
    bridge: *mut RencalBridge,
    groups_json: *const c_char,
) -> *mut c_char {
    if bridge.is_null() {
        return err_json("bridge not initialized");
    }
    let bridge = unsafe { &*bridge };
    let Some(raw) = cstr_opt(groups_json) else {
        return err_json("missing groups_json");
    };
    let groups: BTreeMap<String, Vec<String>> = match serde_json::from_str(&raw) {
        Ok(v) => v,
        Err(e) => return err_json(format!("invalid groups_json: {e}")),
    };

    let mut table = load_rencal_table(&bridge.rencal_config_path);
    let mut group_table = toml::Table::new();
    for (k, slugs) in groups {
        group_table.insert(
            k,
            toml::Value::Array(slugs.into_iter().map(toml::Value::String).collect()),
        );
    }
    table.insert("groups".to_string(), toml::Value::Table(group_table));

    match save_rencal_table(&bridge.rencal_config_path, &table) {
        Ok(()) => ok_json(true),
        Err(e) => err_json(e),
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn rencal_bridge_set_time_format(
    bridge: *mut RencalBridge,
    time_format: *const c_char,
) -> *mut c_char {
    if bridge.is_null() {
        return err_json("bridge not initialized");
    }
    let bridge = unsafe { &*bridge };
    let fmt = match cstr_opt(time_format).as_deref() {
        Some("12h") => TimeFormat::H12,
        Some("24h") => TimeFormat::H24,
        _ => return err_json("expected 12h or 24h"),
    };

    let mut guard = bridge.caldir.write();
    let mut cfg = guard.config().clone();
    cfg.set_time_format(fmt);
    if let Err(e) = guard.save_config(cfg) {
        return err_json(format!("{e}"));
    }
    ok_json(true)
}

#[unsafe(no_mangle)]
pub extern "C" fn rencal_bridge_set_first_day_of_week(
    bridge: *mut RencalBridge,
    day: *const c_char,
) -> *mut c_char {
    if bridge.is_null() {
        return err_json("bridge not initialized");
    }
    let bridge = unsafe { &*bridge };
    let Some(day_str) = cstr_opt(day) else {
        return err_json("missing day");
    };
    if !matches!(day_str.as_str(), "monday" | "sunday") {
        return err_json("expected monday or sunday");
    }
    let mut table = load_rencal_table(&bridge.rencal_config_path);
    table.insert("first_day_of_week".to_string(), toml::Value::String(day_str));
    match save_rencal_table(&bridge.rencal_config_path, &table) {
        Ok(()) => ok_json(true),
        Err(e) => err_json(e),
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn rencal_bridge_set_default_view(
    bridge: *mut RencalBridge,
    view: *const c_char,
) -> *mut c_char {
    if bridge.is_null() {
        return err_json("bridge not initialized");
    }
    let bridge = unsafe { &*bridge };
    let Some(view_str) = cstr_opt(view) else {
        return err_json("missing view");
    };
    if !matches!(view_str.as_str(), "month" | "week" | "day") {
        return err_json("expected month, week, or day");
    }
    let mut table = load_rencal_table(&bridge.rencal_config_path);
    table.insert("default_view".to_string(), toml::Value::String(view_str));
    match save_rencal_table(&bridge.rencal_config_path, &table) {
        Ok(()) => ok_json(true),
        Err(e) => err_json(e),
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn rencal_bridge_create_local_calendar(
    bridge: *mut RencalBridge,
    name: *const c_char,
    color: *const c_char,
) -> *mut c_char {
    if bridge.is_null() {
        return err_json("bridge not initialized");
    }
    let bridge = unsafe { &*bridge };
    let Some(name_str) = cstr_opt(name) else {
        return err_json("missing calendar name");
    };
    let color_str = cstr_opt(color).unwrap_or_else(|| "#7986cb".to_string());
    let base_slug = caldir_core::Calendar::base_slug_for(Some(&name_str));

    let mut cfg = CalendarConfig::default();
    cfg.set_name(Some(name_str));
    cfg.set_color(Some(color_str));

    let guard = bridge.caldir.read();
    match guard.create_calendar(&base_slug, Some(cfg)) {
        Ok(cal) => ok_json(cal.slug().unwrap_or_default().to_string()),
        Err(e) => err_json(format!("{e}")),
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn rencal_bridge_invalidate_cache(
    bridge: *mut RencalBridge,
    calendar_slug: *const c_char,
) {
    if bridge.is_null() {
        return;
    }
    let bridge = unsafe { &*bridge };
    match cstr_opt(calendar_slug) {
        Some(slug) => bridge.cache.mark_stale(Some(&slug)),
        None => bridge.cache.mark_stale(None),
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn rencal_bridge_free_string(ptr: *mut c_char) {
    if !ptr.is_null() {
        unsafe {
            drop(CString::from_raw(ptr));
        }
    }
}
