mod cache;

use cache::PersistentEventCache;
use caldir_core::{
    Attendee, Caldir, Calendar, CalendarConfig, Connection, DateRange, Event, EventChange,
    EventInstanceId, EventTime, ParticipationStatus, ProviderRegistry, Recurrence, Reminder,
    Remote, Status, TimeFormat, expand_in_range,
};
use chrono::{DateTime, Local, NaiveDate, NaiveDateTime, TimeZone, Timelike, Utc};
use futures_util::{StreamExt, stream};
use parking_lot::RwLock;
use rayon::prelude::*;
use serde::{Deserialize, Serialize};
use std::collections::{BTreeMap, HashMap, HashSet};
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
    providers: Vec<String>,
    calendar_dir: String,
    time_format: String,
    default_calendar: Option<String>,
    first_day_of_week: String,
    default_view: String,
    auto_sync_enabled: bool,
    show_week_numbers: bool,
    default_reminder_minutes: i32,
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
    event_color: String,
    read_only: bool,
    is_recurring: bool,
    rrule: String,
    tzid: String,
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
    rrule: Option<String>,
    attendees: Option<Vec<String>>,
    reminders: Option<Vec<i64>>,
    tzid: Option<String>,
    recurrence_scope: Option<String>,
    event_color: Option<String>,
}

#[derive(Serialize)]
struct SyncFailureDto {
    calendar_slug: Option<String>,
    message: String,
}

#[derive(Serialize)]
struct MassDeleteDto {
    calendar_slug: String,
    delete_count: u32,
}

#[derive(Serialize)]
struct SyncResultDto {
    synced_calendars: usize,
    changed_calendars: usize,
    failures: Vec<SyncFailureDto>,
    pending_mass_deletes: Vec<MassDeleteDto>,
}

const DEFAULT_COLORS: &[&str] = &[
    "#7986cb", "#33b679", "#8e24aa", "#e67c73", "#f6bf26", "#f4511e", "#039be5", "#0b8043",
];

/// Google Calendar's per-event colors by `X-GOOGLE-COLOR-ID` (from Google API `colors.get`).
const GOOGLE_EVENT_COLORS: &[(&str, &str)] = &[
    ("1", "#7986cb"),
    ("2", "#33b679"),
    ("3", "#8e24aa"),
    ("4", "#e67c73"),
    ("5", "#f6bf26"),
    ("6", "#f4511e"),
    ("7", "#039be5"),
    ("8", "#616161"),
    ("9", "#3f51b5"),
    ("10", "#0b8043"),
    ("11", "#d50000"),
];

fn google_event_color(event: &Event) -> Option<&'static str> {
    let id = event.x_property("X-GOOGLE-COLOR-ID")?;
    GOOGLE_EVENT_COLORS
        .iter()
        .find(|(color_id, _)| *color_id == id)
        .map(|(_, hex)| *hex)
}

fn google_color_id_for_hex(hex: &str) -> Option<&'static str> {
    let trimmed = hex.trim();
    GOOGLE_EVENT_COLORS
        .iter()
        .find(|(_, h)| h.eq_ignore_ascii_case(trimmed))
        .map(|(id, _)| *id)
}

fn apply_google_event_color(event: &mut Event, color: Option<&str>, allow_google_color: bool) {
    if !allow_google_color {
        event
            .x_properties
            .retain(|p| p.name != "X-GOOGLE-COLOR-ID");
        return;
    }
    let Some(raw) = color else {
        return;
    };
    event
        .x_properties
        .retain(|p| p.name != "X-GOOGLE-COLOR-ID");
    let trimmed = raw.trim();
    if trimmed.is_empty() {
        return;
    }
    if let Some(id) = google_color_id_for_hex(trimmed) {
        event
            .x_properties
            .push(caldir_core::XProperty::new("X-GOOGLE-COLOR-ID", id));
    }
}

fn is_google_calendar(cal: &Calendar) -> bool {
    cal.remote_config()
        .is_some_and(|rc| rc.provider_slug().as_str() == "google")
}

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

fn read_qt_value<'a>(table: &'a toml::Table, key: &str) -> Option<&'a toml::Value> {
    table
        .get("qt")
        .and_then(|v| v.as_table())
        .and_then(|qt| qt.get(key))
        .or_else(|| table.get(key))
}

fn set_qt_value(table: &mut toml::Table, key: &str, value: toml::Value) {
    table.remove(key);
    let qt = match table.get_mut("qt") {
        Some(toml::Value::Table(t)) => t,
        _ => {
            table.insert("qt".to_string(), toml::Value::Table(toml::Table::new()));
            match table.get_mut("qt") {
                Some(toml::Value::Table(t)) => t,
                _ => unreachable!(),
            }
        }
    };
    qt.insert(key.to_string(), value);
}

fn remove_qt_value(table: &mut toml::Table, key: &str) {
    table.remove(key);
    let remove_table = match table.get_mut("qt") {
        Some(toml::Value::Table(qt)) => {
            qt.remove(key);
            qt.is_empty()
        }
        _ => false,
    };
    if remove_table {
        table.remove("qt");
    }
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
    master_rrule: Option<&str>,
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

    let rrule = e
        .recurrence
        .as_ref()
        .map(|r| r.rrule.clone())
        .or_else(|| master_rrule.map(str::to_owned))
        .unwrap_or_default();

    let tzid = match &e.start {
        EventTime::DateTimeZoned { tzid, .. } => tzid.clone(),
        EventTime::DateTimeUtc(_) => "UTC".to_string(),
        _ => String::new(),
    };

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
        color: google_event_color(e)
            .unwrap_or(cal_color)
            .to_string(),
        event_color: google_event_color(e).unwrap_or_default().to_string(),
        read_only,
        is_recurring,
        rrule,
        tzid,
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

    let tzid = input
        .tzid
        .as_deref()
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(str::to_owned)
        .unwrap_or_else(|| iana_time_zone::get_timezone().unwrap_or_else(|_| "UTC".to_string()));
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

                let recurring_rrules: HashMap<&str, &str> = parsed
                    .iter()
                    .filter_map(|e| {
                        e.recurrence
                            .as_ref()
                            .map(|r| (e.uid.as_str(), r.rrule.as_str()))
                    })
                    .collect();

                let mut cal_out = Vec::new();
                for ev in expand_in_range(parsed.iter().cloned(), range_start, range_end) {
                    if ev.status == Status::Cancelled {
                        continue;
                    }
                    let master_rrule = recurring_rrules.get(ev.uid.as_str()).copied();
                    let is_rec = ev.recurrence.is_some()
                        || ev.recurrence_id.is_some()
                        || master_rrule.is_some();
                    cal_out.push(to_event_dto(
                        &ev,
                        slug,
                        &color,
                        cal_email.as_deref(),
                        read_only,
                        is_rec,
                        master_rrule,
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

    // Cap Rayon's global thread pool so high-core CPUs don't keep 16-24 idle worker threads
    // and per-thread glibc malloc arenas alive after cold .ics parsing finishes.
    static RAYON_INIT: std::sync::Once = std::sync::Once::new();
    RAYON_INIT.call_once(|| {
        let rayon_threads = std::thread::available_parallelism()
            .map(|n| n.get().clamp(2, 4))
            .unwrap_or(4);
        let _ = rayon::ThreadPoolBuilder::new()
            .num_threads(rayon_threads)
            .build_global();
    });

    // Remote sync is I/O-bound (provider subprocesses + HTTP); 2 async workers easily saturate
    // concurrent calendar syncs, and idle blocking threads exit after 10s.
    let Ok(rt) = tokio::runtime::Builder::new_multi_thread()
        .enable_all()
        .worker_threads(2)
        .max_blocking_threads(4)
        .thread_keep_alive(std::time::Duration::from_secs(10))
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
    let default_view = match read_qt_value(&rtable, "default_view").and_then(|v| v.as_str()) {
        Some("month") => "month".to_string(),
        Some("day") => "day".to_string(),
        Some("year") => "year".to_string(),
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
    let default_reminder_minutes = cfg
        .default_reminders()
        .and_then(|list| list.first().map(|r| r.minutes_before_start as i32))
        .or_else(|| {
            read_qt_value(&rtable, "default_reminder_minutes")
                .and_then(|v| v.as_integer())
                .map(|n| n as i32)
        })
        .unwrap_or(10);
    let mut providers: Vec<String> = guard
        .providers()
        .slugs()
        .into_iter()
        .map(|s| s.to_string())
        .collect();
    providers.sort();
    let groups = read_groups_from_table(&rtable);
    let viewer_tzid = iana_time_zone::get_timezone().unwrap_or_else(|_| "UTC".to_string());

    ok_json(SnapshotDto {
        calendars,
        providers,
        calendar_dir,
        time_format,
        default_calendar,
        first_day_of_week,
        default_view,
        auto_sync_enabled,
        show_week_numbers,
        default_reminder_minutes,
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
                        ev.recurrence.as_ref().map(|r| r.rrule.as_str()),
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

fn apply_attendees(existing: &[Attendee], emails: &[String]) -> Vec<Attendee> {
    let mut out = Vec::new();
    let mut seen = std::collections::HashSet::new();
    for raw in emails {
        let trimmed = raw.trim();
        if trimmed.is_empty() {
            continue;
        }
        let lower = trimmed.to_lowercase();
        if !seen.insert(lower.clone()) {
            continue;
        }
        if let Some(prev) = existing.iter().find(|a| a.email.to_lowercase() == lower) {
            out.push(prev.clone());
        } else {
            out.push(Attendee::new(trimmed));
        }
    }
    out
}

fn apply_reminders(mins: &[i64]) -> Vec<Reminder> {
    let mut out: Vec<Reminder> = mins
        .iter()
        .copied()
        .filter(|&m| m >= 0)
        .map(Reminder::from_minutes)
        .collect();
    out.sort();
    out.dedup();
    out
}

fn apply_optional_fields(
    event: &mut Event,
    input: &CreateOrUpdateEventInput,
    allow_google_color: bool,
) {
    event.summary = Some(input.summary.clone());
    event.description = input.description.clone().filter(|s| !s.is_empty());
    event.location = input.location.clone().filter(|s| !s.is_empty());
    event.url = input.url.clone().filter(|s| !s.is_empty());
    if let Some(ref emails) = input.attendees {
        event.attendees = apply_attendees(&event.attendees, emails);
    }
    if let Some(ref mins) = input.reminders {
        event.reminders = apply_reminders(mins);
    }
    if let Some(ref rrule_raw) = input.rrule {
        let trimmed = rrule_raw.trim();
        if trimmed.is_empty() {
            event.recurrence = None;
        } else if let Some(existing) = event.recurrence.as_mut() {
            existing.rrule = trimmed.to_string();
        } else {
            event.recurrence = Some(Recurrence::new(trimmed));
        }
    }
    apply_google_event_color(event, input.event_color.as_deref(), allow_google_color);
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

    let mut event = Event::new(input.summary.clone(), start);
    event.end = Some(end);
    apply_optional_fields(&mut event, &input, is_google_calendar(&calendar));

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
    let is_rec = created.event().recurrence.is_some();
    let master_rrule = created.event().recurrence.as_ref().map(|r| r.rrule.as_str());
    let dto = to_event_dto(
        created.event(),
        &input.calendar_slug,
        &color,
        cal_email.as_deref(),
        false,
        is_rec,
        master_rrule,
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
    let scope = input.recurrence_scope.as_deref().unwrap_or("this");
    let moving = input
        .new_calendar_slug
        .as_ref()
        .is_some_and(|s| s != &input.calendar_slug);

    // Scope "following": split recurring series at the edited instance start, then apply edits to the new master.
    if scope == "following" {
        if moving {
            return err_json("Cannot move a split recurring series to another calendar");
        }
        let uid = id.uid().clone();
        let new_rec = input
            .rrule
            .as_deref()
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .map(Recurrence::new)
            .or_else(|| {
                calendar
                    .master_event_for(uid.as_str())
                    .ok()
                    .flatten()
                    .and_then(|m| m.recurrence)
            });

        let split_start = id
            .recurrence_id()
            .map(|r| r.as_event_time().clone())
            .unwrap_or_else(|| start.clone());
        let split_master = match calendar.split_recurring_series_at(&uid, split_start, end.clone(), new_rec) {
            Ok(m) => m,
            Err(e) => return err_json(format!("{e}")),
        };
        let new_id = split_master.event_instance_id();
        if let Ok(Some(mut ce)) = calendar.event_by_instance_id(&new_id) {
            let mut updated = ce.event().clone();
            apply_optional_fields(&mut updated, &input, is_google_calendar(&calendar));
            updated.start = start;
            updated.end = Some(end);
            updated.last_modified = Some(Utc::now());
            updated.sequence += 1;
            if let Err(e) = ce.update(updated) {
                return err_json(format!("{e}"));
            }
        }
        bridge.cache.mark_stale(Some(&input.calendar_slug));
        return ok_json(true);
    }

    // Scope "all": update the recurring master directly (keeping its original start date unless non-instance).
    if scope == "all" {
        let uid_str = id.uid().as_str();
        let events = match calendar.events() {
            Ok(evs) => evs,
            Err(e) => return err_json(format!("{e}")),
        };
        if let Some(mut master_ce) = events
            .into_iter()
            .find(|ce| ce.event().uid.as_str() == uid_str && ce.event().recurrence.is_some())
        {
            let mut updated = master_ce.event().clone();
            apply_optional_fields(&mut updated, &input, is_google_calendar(&calendar));
            if id.recurrence_id().is_none() {
                updated.start = start;
                updated.end = Some(end);
            } else {
                // Keep master's start date, update wall-clock time-of-day & duration when timed.
                if let (
                    EventTime::DateTimeZoned { datetime: ms, .. },
                    EventTime::DateTimeZoned { datetime: ns, tzid: ntz },
                    EventTime::DateTimeZoned { datetime: ne, .. },
                ) = (&updated.start, &start, &end)
                {
                    let dur = *ne - *ns;
                    let new_ms = NaiveDateTime::new(ms.date(), ns.time());
                    updated.start = EventTime::DateTimeZoned {
                        datetime: new_ms,
                        tzid: ntz.clone(),
                    };
                    updated.end = Some(EventTime::DateTimeZoned {
                        datetime: new_ms + dur,
                        tzid: ntz.clone(),
                    });
                }
            }
            updated.last_modified = Some(Utc::now());
            updated.sequence += 1;
            if let Err(e) = master_ce.update(updated) {
                return err_json(format!("{e}"));
            }
            bridge.cache.mark_stale(Some(&input.calendar_slug));
            return ok_json(true);
        }
    }

    if id.recurrence_id().is_some() {
        if moving {
            return err_json("Cannot move a single recurring instance to another calendar");
        }
        let allow_google = is_google_calendar(&calendar);
        let res = calendar.update_recurring_instance(&id, |event| {
            event.summary = Some(input.summary.clone());
            event.description = input.description.clone().filter(|s| !s.is_empty());
            event.location = input.location.clone().filter(|s| !s.is_empty());
            event.url = input.url.clone().filter(|s| !s.is_empty());
            if let Some(ref emails) = input.attendees {
                event.attendees = apply_attendees(&event.attendees, emails);
            }
            if let Some(ref mins) = input.reminders {
                event.reminders = apply_reminders(mins);
            }
            apply_google_event_color(event, input.event_color.as_deref(), allow_google);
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
    let allow_color = if moving {
        let new_slug = input.new_calendar_slug.as_ref().unwrap();
        bridge
            .caldir
            .read()
            .calendar(new_slug)
            .map(|c| is_google_calendar(&c))
            .unwrap_or(false)
    } else {
        is_google_calendar(&calendar)
    };
    apply_optional_fields(&mut updated, &input, allow_color);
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

fn delete_event_scoped_impl(
    bridge: &RencalBridge,
    slug: &str,
    id_str: &str,
    uid_override: Option<&str>,
    scope: &str,
) -> Result<(), String> {
    let calendar = bridge
        .caldir
        .read()
        .calendar(slug)
        .map_err(|e| format!("{e}"))?;
    let instance_id = EventInstanceId::from(id_str);
    let uid_str = uid_override
        .filter(|s| !s.is_empty())
        .unwrap_or_else(|| instance_id.uid().as_str());

    match scope {
        "all" => {
            let events = calendar.events().map_err(|e| format!("{e}"))?;
            for ce in events
                .into_iter()
                .filter(|ce| ce.event().uid.as_str() == uid_str)
            {
                ce.delete().map_err(|e| format!("{e}"))?;
            }
        }
        "following" => {
            let events = calendar.events().map_err(|e| format!("{e}"))?;
            let split_time = instance_id.recurrence_id().map(|r| r.as_event_time().clone());
            let mut master_opt = None;
            let mut overrides_to_delete = Vec::new();
            for ce in events {
                if ce.event().uid.as_str() != uid_str {
                    continue;
                }
                if ce.event().recurrence.is_some() {
                    master_opt = Some(ce);
                } else if let Some(ref st) = split_time {
                    if ce.event().start.to_utc() >= st.to_utc() {
                        overrides_to_delete.push(ce);
                    }
                } else {
                    overrides_to_delete.push(ce);
                }
            }
            if let Some(mut master_ce) = master_opt {
                if let Some(ref st) = split_time {
                    if st.to_utc() <= master_ce.event().start.to_utc() {
                        master_ce.delete().map_err(|e| format!("{e}"))?;
                    } else if let Some(rec) = master_ce.event().recurrence.as_ref() {
                        let truncated = rec.truncate_before(&master_ce.event().start, st);
                        let mut updated = master_ce.event().clone();
                        updated.recurrence = Some(truncated);
                        updated.last_modified = Some(Utc::now());
                        updated.sequence += 1;
                        master_ce.update(updated).map_err(|e| format!("{e}"))?;
                    }
                } else {
                    master_ce.delete().map_err(|e| format!("{e}"))?;
                }
            }
            for ce in overrides_to_delete {
                ce.delete().map_err(|e| format!("{e}"))?;
            }
        }
        _ => {
            if instance_id.recurrence_id().is_some() {
                calendar
                    .delete_recurring_instance(&instance_id)
                    .map_err(|e| format!("{e}"))?;
            } else {
                match calendar
                    .event_by_instance_id(&instance_id)
                    .map_err(|e| format!("{e}"))?
                {
                    Some(ev) => ev.delete().map_err(|e| format!("{e}"))?,
                    None => return Err(format!("Event not found: {id_str}")),
                }
            }
        }
    }

    bridge.cache.mark_stale(Some(slug));
    Ok(())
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
    match delete_event_scoped_impl(bridge, &slug, &id_str, None, "this") {
        Ok(()) => ok_json(true),
        Err(e) => err_json(e),
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn rencal_bridge_delete_event_scoped(
    bridge: *mut RencalBridge,
    calendar_slug: *const c_char,
    event_id: *const c_char,
    uid: *const c_char,
    scope: *const c_char,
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
    let uid_opt = cstr_opt(uid);
    let scope_str = cstr_opt(scope).unwrap_or_else(|| "this".to_string());
    match delete_event_scoped_impl(bridge, &slug, &id_str, uid_opt.as_deref(), &scope_str) {
        Ok(()) => ok_json(true),
        Err(e) => err_json(e),
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn rencal_bridge_rsvp(
    bridge: *mut RencalBridge,
    calendar_slug: *const c_char,
    event_id: *const c_char,
    status: *const c_char,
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
    let partstat = match cstr_opt(status).as_deref() {
        Some("accepted") => ParticipationStatus::Accepted,
        Some("tentative") => ParticipationStatus::Tentative,
        Some("declined") => ParticipationStatus::Declined,
        _ => return err_json("expected accepted, tentative, or declined"),
    };

    let calendar = match bridge.caldir.read().calendar(&slug) {
        Ok(c) => c,
        Err(e) => return err_json(format!("{e}")),
    };
    let Some(user_email) = calendar.remote_email().map(str::to_owned) else {
        return err_json("Calendar has no account email");
    };

    let instance_id = EventInstanceId::from(id_str.as_str());
    let res: Result<(), String> = if instance_id.recurrence_id().is_some() {
        let mut inner = Ok(());
        match calendar.update_recurring_instance(&instance_id, |event| {
            inner = event
                .set_attendee_status(&user_email, partstat)
                .map_err(|e| format!("{e}"));
        }) {
            Ok(_) => inner,
            Err(e) => Err(format!("{e}")),
        }
    } else {
        match calendar.event_by_instance_id(&instance_id) {
            Ok(Some(mut ce)) => ce
                .update_attendee_status(&user_email, partstat)
                .map_err(|e| format!("{e}")),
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

enum SyncSpec {
    ConfigError {
        slug: String,
        message: String,
    },
    Remote {
        slug: String,
        cal_path: PathBuf,
        remote_res: Result<Remote, String>,
    },
}

struct SyncOutcome {
    changed: bool,
    mass_delete: Option<MassDeleteDto>,
    result: Result<(), SyncFailureDto>,
}

/// Discovers remote calendars for sync without eagerly parsing `.caldir/state/bases/*.ics`.
/// Unlike the UI fast-list helper, config parse errors are preserved as sync failures
/// so a corrupt `.caldir/config.toml` never silently produces "Up-to-date".
fn discover_sync_specs(
    guard: &Caldir,
    filter_slugs: Option<&[String]>,
) -> Vec<SyncSpec> {
    let data_dir = guard.config().data_dir();
    let mut slugs: Vec<String> = match filter_slugs {
        Some(requested) => requested
            .iter()
            .filter(|s| !s.is_empty() && !s.starts_with('.') && data_dir.join(s).is_dir())
            .cloned()
            .collect(),
        None => std::fs::read_dir(&data_dir)
            .into_iter()
            .flatten()
            .flatten()
            .filter_map(|entry| {
                let name = entry.file_name().to_str()?.to_owned();
                if name.starts_with('.') || !entry.path().is_dir() {
                    return None;
                }
                Some(name)
            })
            .collect(),
    };
    slugs.sort();
    slugs.dedup();

    let mut specs = Vec::new();
    for slug in slugs {
        let cal_path = data_dir.join(&slug);
        let cfg_path = cal_path.join(".caldir").join("config.toml");
        match CalendarConfig::load_optional(&cfg_path) {
            Err(e) => specs.push(SyncSpec::ConfigError {
                slug,
                message: format!("{e}"),
            }),
            Ok(Some(cfg)) => {
                if let Some(remote_cfg) = cfg.remote_config() {
                    let params = extract_remote_params(remote_cfg);
                    let remote_res = guard
                        .provider(remote_cfg.provider_slug())
                        .map(|p| Remote::new(p.clone(), params))
                        .map_err(|e| format!("{e}"));
                    specs.push(SyncSpec::Remote {
                        slug,
                        cal_path,
                        remote_res,
                    });
                }
            }
            Ok(None) => {}
        }
    }
    specs
}

fn sync_calendars_impl(
    bridge: &RencalBridge,
    filter_slugs: Option<&[String]>,
    force_deletes: bool,
) -> SyncResultDto {
    let profile = std::env::var_os("RENCAL_PROFILE").is_some();
    let total_t0 = Instant::now();

    let specs = {
        let guard = bridge.caldir.read();
        discover_sync_specs(&guard, filter_slugs)
    };

    let range = DateRange::default_sync_window();
    let cache = bridge.cache.clone();

    // True multi-threaded parallelism: each calendar loads its CalendarState on a blocking
    // thread, diffs against remote concurrently, and skips apply_incoming/outgoing when empty.
    let outcomes: Vec<SyncOutcome> = bridge.rt.block_on(async {
        stream::iter(specs)
            .map(|spec| {
                let range = range.clone();
                let cache = cache.clone();
                async move {
                    let handle = tokio::spawn(async move {
                        let t0 = Instant::now();
                        let (slug, cal_path, remote_res) = match spec {
                            SyncSpec::ConfigError { slug, message } => {
                                if profile {
                                    eprintln!(
                                        "[profile] sync {slug}: status=err stage=config total={}ms",
                                        t0.elapsed().as_millis()
                                    );
                                }
                                return SyncOutcome {
                                    changed: false,
                                    mass_delete: None,
                                    result: Err(SyncFailureDto {
                                        calendar_slug: Some(slug),
                                        message,
                                    }),
                                };
                            }
                            SyncSpec::Remote {
                                slug,
                                cal_path,
                                remote_res,
                            } => (slug, cal_path, remote_res),
                        };

                        let mut load_ms = 0u128;
                        let mut diff_ms = 0u128;
                        let mut pull_ms = 0u128;
                        let mut push_ms = 0u128;
                        let mut in_count = 0usize;
                        let mut out_count = 0usize;
                        let mut changed = false;
                        let mut mass_delete: Option<MassDeleteDto> = None;

                        let result: Result<(), SyncFailureDto> = async {
                            let remote = remote_res.map_err(|msg| SyncFailureDto {
                                calendar_slug: Some(slug.clone()),
                                message: msg,
                            })?;

                            let load_t0 = Instant::now();
                            let cal_slug = slug.clone();
                            let calendar =
                                tokio::task::spawn_blocking(move || Calendar::load(&cal_path))
                                    .await
                                    .map_err(|e| SyncFailureDto {
                                        calendar_slug: Some(cal_slug.clone()),
                                        message: format!("sync task join failed: {e}"),
                                    })?
                                    .map_err(|e| SyncFailureDto {
                                        calendar_slug: Some(cal_slug),
                                        message: format!("{e}"),
                                    })?;
                            load_ms = load_t0.elapsed().as_millis();

                            let mut connection = Connection::new(calendar, remote);

                            let diff_t0 = Instant::now();
                            let diff =
                                connection.diff(&range).await.map_err(|e| SyncFailureDto {
                                    calendar_slug: Some(slug.clone()),
                                    message: format!("{e}"),
                                })?;
                            diff_ms = diff_t0.elapsed().as_millis();
                            in_count = diff.incoming().len();
                            out_count = diff.outgoing().len();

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
                                if force_deletes || delete_count < MASS_DELETE_THRESHOLD {
                                    let push_t0 = Instant::now();
                                    let push_res = connection.apply_outgoing_diff(&diff).await;
                                    push_ms = push_t0.elapsed().as_millis();
                                    cache.mark_stale(Some(&slug));
                                    changed = true;
                                    push_res.map_err(|e| SyncFailureDto {
                                        calendar_slug: Some(slug.clone()),
                                        message: format!("{e}"),
                                    })?;
                                } else {
                                    mass_delete = Some(MassDeleteDto {
                                        calendar_slug: slug.clone(),
                                        delete_count,
                                    });
                                }
                            }

                            Ok(())
                        }
                        .await;

                        if profile {
                            let status = if result.is_ok() { "ok" } else { "err" };
                            eprintln!(
                                "[profile] sync {slug}: status={status} load={load_ms}ms diff={diff_ms}ms (in={in_count} out={out_count}) pull={pull_ms}ms push={push_ms}ms total={}ms",
                                t0.elapsed().as_millis()
                            );
                        }

                        SyncOutcome {
                            changed,
                            mass_delete,
                            result,
                        }
                    });

                    match handle.await {
                        Ok(outcome) => outcome,
                        Err(e) => SyncOutcome {
                            changed: false,
                            mass_delete: None,
                            result: Err(SyncFailureDto {
                                calendar_slug: None,
                                message: format!("sync task panicked: {e}"),
                            }),
                        },
                    }
                }
            })
            .buffer_unordered(SYNC_CONCURRENCY)
            .collect()
            .await
    });

    let synced_calendars = outcomes.iter().filter(|o| o.result.is_ok()).count();
    let changed_calendars = outcomes.iter().filter(|o| o.changed).count();
    let mut failures = Vec::new();
    let mut pending_mass_deletes = Vec::new();
    for o in outcomes {
        if let Some(md) = o.mass_delete {
            pending_mass_deletes.push(md);
        }
        if let Err(err) = o.result {
            failures.push(err);
        }
    }

    if profile {
        let scope = match filter_slugs {
            Some(s) => s.join(","),
            None => "ALL".to_string(),
        };
        eprintln!(
            "[profile] sync {scope}: total={}ms (calendars={synced_calendars} changed={changed_calendars} failures={})",
            total_t0.elapsed().as_millis(),
            failures.len()
        );
    }

    SyncResultDto {
        synced_calendars,
        changed_calendars,
        failures,
        pending_mass_deletes,
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn rencal_bridge_sync(bridge: *mut RencalBridge) -> *mut c_char {
    if bridge.is_null() {
        return err_json("bridge not initialized");
    }
    let bridge = unsafe { &*bridge };
    ok_json(sync_calendars_impl(bridge, None, false))
}

#[unsafe(no_mangle)]
pub extern "C" fn rencal_bridge_sync_calendars(
    bridge: *mut RencalBridge,
    slugs_json: *const c_char,
) -> *mut c_char {
    if bridge.is_null() {
        return err_json("bridge not initialized");
    }
    let bridge = unsafe { &*bridge };
    let Some(raw) = cstr_opt(slugs_json) else {
        return err_json("missing slugs_json");
    };
    let slugs: Vec<String> = match serde_json::from_str(&raw) {
        Ok(v) => v,
        Err(e) => return err_json(format!("invalid slugs_json: {e}")),
    };
    ok_json(sync_calendars_impl(bridge, Some(&slugs), false))
}

#[unsafe(no_mangle)]
pub extern "C" fn rencal_bridge_sync_force_deletes(
    bridge: *mut RencalBridge,
    slugs_json: *const c_char,
) -> *mut c_char {
    if bridge.is_null() {
        return err_json("bridge not initialized");
    }
    let bridge = unsafe { &*bridge };
    let Some(raw) = cstr_opt(slugs_json) else {
        return err_json("missing slugs_json");
    };
    let slugs: Vec<String> = match serde_json::from_str(&raw) {
        Ok(v) => v,
        Err(e) => return err_json(format!("invalid slugs_json: {e}")),
    };
    ok_json(sync_calendars_impl(bridge, Some(&slugs), true))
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
    if !matches!(view_str.as_str(), "month" | "week" | "day" | "year") {
        return err_json("expected month, week, day, or year");
    }
    let mut table = load_rencal_table(&bridge.rencal_config_path);
    set_qt_value(&mut table, "default_view", toml::Value::String(view_str));
    match save_rencal_table(&bridge.rencal_config_path, &table) {
        Ok(()) => ok_json(true),
        Err(e) => err_json(e),
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn rencal_bridge_set_auto_sync(
    bridge: *mut RencalBridge,
    enabled: i32,
) -> *mut c_char {
    if bridge.is_null() {
        return err_json("bridge not initialized");
    }
    let bridge = unsafe { &*bridge };
    let mut table = load_rencal_table(&bridge.rencal_config_path);
    table.insert(
        "auto_sync_enabled".to_string(),
        toml::Value::Boolean(enabled != 0),
    );
    match save_rencal_table(&bridge.rencal_config_path, &table) {
        Ok(()) => ok_json(true),
        Err(e) => err_json(e),
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn rencal_bridge_set_show_week_numbers(
    bridge: *mut RencalBridge,
    enabled: i32,
) -> *mut c_char {
    if bridge.is_null() {
        return err_json("bridge not initialized");
    }
    let bridge = unsafe { &*bridge };
    let mut table = load_rencal_table(&bridge.rencal_config_path);
    table.insert(
        "show_week_numbers".to_string(),
        toml::Value::Boolean(enabled != 0),
    );
    match save_rencal_table(&bridge.rencal_config_path, &table) {
        Ok(()) => ok_json(true),
        Err(e) => err_json(e),
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn rencal_bridge_set_default_reminder(
    bridge: *mut RencalBridge,
    minutes: i32,
) -> *mut c_char {
    if bridge.is_null() {
        return err_json("bridge not initialized");
    }
    let bridge = unsafe { &*bridge };
    let mut guard = bridge.caldir.write();
    let mut cfg = guard.config().clone();
    if minutes < 0 {
        cfg.set_default_reminders(None);
    } else {
        cfg.set_default_reminders(Some(vec![caldir_core::Reminder::from_minutes(
            minutes as i64,
        )]));
    }
    if let Err(e) = guard.save_config(cfg) {
        return err_json(format!("{e}"));
    }
    drop(guard);

    let mut table = load_rencal_table(&bridge.rencal_config_path);
    if minutes < 0 {
        set_qt_value(
            &mut table,
            "default_reminder_minutes",
            toml::Value::Integer(-1),
        );
    } else {
        remove_qt_value(&mut table, "default_reminder_minutes");
    }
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
pub extern "C" fn rencal_bridge_rename_calendar(
    bridge: *mut RencalBridge,
    slug: *const c_char,
    new_name: *const c_char,
) -> *mut c_char {
    if bridge.is_null() {
        return err_json("bridge not initialized");
    }
    let bridge = unsafe { &*bridge };
    let Some(slug_str) = cstr_opt(slug) else {
        return err_json("missing slug");
    };
    let Some(name_str) = cstr_opt(new_name) else {
        return err_json("missing new_name");
    };
    let cal_path = bridge.caldir.read().config().data_dir().join(&slug_str);
    if !cal_path.is_dir() {
        return err_json(format!("Calendar not found: {slug_str}"));
    }
    let cfg_path = cal_path.join(".caldir").join("config.toml");
    let mut cfg = CalendarConfig::load_optional(&cfg_path)
        .ok()
        .flatten()
        .unwrap_or_default();
    cfg.set_name(Some(name_str.trim().to_string()));
    if let Some(parent) = cfg_path.parent() {
        let _ = std::fs::create_dir_all(parent);
    }
    match cfg.write(&cfg_path) {
        Ok(()) => ok_json(true),
        Err(e) => err_json(format!("{e}")),
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn rencal_bridge_set_calendar_color(
    bridge: *mut RencalBridge,
    slug: *const c_char,
    color: *const c_char,
) -> *mut c_char {
    if bridge.is_null() {
        return err_json("bridge not initialized");
    }
    let bridge = unsafe { &*bridge };
    let Some(slug_str) = cstr_opt(slug) else {
        return err_json("missing slug");
    };
    let Some(color_str) = cstr_opt(color) else {
        return err_json("missing color");
    };
    let cal_path = bridge.caldir.read().config().data_dir().join(&slug_str);
    if !cal_path.is_dir() {
        return err_json(format!("Calendar not found: {slug_str}"));
    }
    let cfg_path = cal_path.join(".caldir").join("config.toml");
    let mut cfg = CalendarConfig::load_optional(&cfg_path)
        .ok()
        .flatten()
        .unwrap_or_default();
    cfg.set_color(Some(color_str.trim().to_string()));
    if let Some(parent) = cfg_path.parent() {
        let _ = std::fs::create_dir_all(parent);
    }
    match cfg.write(&cfg_path) {
        Ok(()) => ok_json(true),
        Err(e) => err_json(format!("{e}")),
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn rencal_bridge_delete_calendar(
    bridge: *mut RencalBridge,
    slug: *const c_char,
) -> *mut c_char {
    if bridge.is_null() {
        return err_json("bridge not initialized");
    }
    let bridge = unsafe { &*bridge };
    let Some(slug_str) = cstr_opt(slug) else {
        return err_json("missing slug");
    };
    if slug_str.contains('/') || slug_str.contains("..") {
        return err_json("invalid calendar slug");
    }
    let cal_path = bridge.caldir.read().config().data_dir().join(&slug_str);
    if cal_path.is_dir() {
        if let Err(e) = std::fs::remove_dir_all(&cal_path) {
            return err_json(format!("failed to remove calendar: {e}"));
        }
    }
    bridge.cache.mark_stale(Some(&slug_str));
    let mut guard = bridge.caldir.write();
    if guard.config().default_calendar_slug() == Some(slug_str.as_str()) {
        let mut cfg = guard.config().clone();
        cfg.set_default_calendar_slug(None);
        let _ = guard.save_config(cfg);
    }
    ok_json(true)
}

#[unsafe(no_mangle)]
pub extern "C" fn rencal_bridge_set_default_calendar(
    bridge: *mut RencalBridge,
    slug: *const c_char,
) -> *mut c_char {
    if bridge.is_null() {
        return err_json("bridge not initialized");
    }
    let bridge = unsafe { &*bridge };
    let slug_opt = cstr_opt(slug);
    let mut guard = bridge.caldir.write();
    let mut cfg = guard.config().clone();
    cfg.set_default_calendar_slug(slug_opt);
    match guard.save_config(cfg) {
        Ok(()) => ok_json(true),
        Err(e) => err_json(format!("{e}")),
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn rencal_bridge_delete_account(
    bridge: *mut RencalBridge,
    provider: *const c_char,
    account: *const c_char,
) -> *mut c_char {
    if bridge.is_null() {
        return err_json("bridge not initialized");
    }
    let bridge = unsafe { &*bridge };
    let Some(prov_str) = cstr_opt(provider) else {
        return err_json("missing provider");
    };
    let Some(acc_str) = cstr_opt(account) else {
        return err_json("missing account");
    };
    let data_dir = bridge.caldir.read().config().data_dir();
    let mut removed = Vec::new();
    for cal in list_calendar_configs_fast(&data_dir) {
        let matches = cal
            .config
            .as_ref()
            .and_then(|c| c.remote_config())
            .is_some_and(|r| {
                r.provider_slug().to_string() == prov_str
                    && r.account_identifier() == Some(acc_str.as_str())
            });
        if matches {
            let path = data_dir.join(&cal.slug);
            if let Err(e) = std::fs::remove_dir_all(&path) {
                return err_json(format!("failed to remove {}: {e}", cal.slug));
            }
            bridge.cache.mark_stale(Some(&cal.slug));
            removed.push(cal.slug);
        }
    }
    ok_json(removed.len())
}

#[derive(Deserialize)]
struct ConnectProviderInput {
    provider: String,
    #[serde(default = "default_true")]
    hosted: bool,
    #[serde(default)]
    credentials: HashMap<String, String>,
}

fn default_true() -> bool {
    true
}

#[derive(Serialize)]
struct ConnectFieldDto {
    id: String,
    label: String,
    secret: bool,
}

#[derive(Serialize)]
struct ConnectProviderDto {
    status: String, // "done" | "needs_credentials"
    added_calendars: usize,
    fields: Vec<ConnectFieldDto>,
}

fn percent_decode(s: &str) -> String {
    let bytes = s.as_bytes();
    let mut out = Vec::with_capacity(bytes.len());
    let mut i = 0;
    while i < bytes.len() {
        if bytes[i] == b'+' {
            out.push(b' ');
            i += 1;
        } else if bytes[i] == b'%'
            && i + 2 < bytes.len()
            && let (Ok(hi), Ok(lo)) = (
                u8::from_str_radix(&s[i + 1..i + 2], 16),
                u8::from_str_radix(&s[i + 2..i + 3], 16),
            )
        {
            out.push((hi << 4) | lo);
            i += 3;
        } else {
            out.push(bytes[i]);
            i += 1;
        }
    }
    String::from_utf8_lossy(&out).into_owned()
}

fn parse_query_params(request_line: &str) -> HashMap<String, String> {
    let mut out = HashMap::new();
    let Some(target) = request_line.split_whitespace().nth(1) else {
        return out;
    };
    let Some((_, query)) = target.split_once('?') else {
        return out;
    };
    for pair in query.split('&') {
        if pair.is_empty() {
            continue;
        }
        let (k, v) = pair.split_once('=').unwrap_or((pair, ""));
        out.insert(percent_decode(k), percent_decode(v));
    }
    out
}

async fn await_oauth_callback(
    listener: tokio::net::TcpListener,
) -> Result<HashMap<String, String>, String> {
    use tokio::io::{AsyncBufReadExt, AsyncWriteExt, BufReader};
    let (mut stream, _) = tokio::time::timeout(
        std::time::Duration::from_secs(180),
        listener.accept(),
    )
    .await
    .map_err(|_| "Timed out waiting for browser OAuth callback".to_string())?
    .map_err(|e| format!("Callback accept failed: {e}"))?;

    let mut reader = BufReader::new(&mut stream);
    let mut req_line = String::new();
    reader
        .read_line(&mut req_line)
        .await
        .map_err(|e| format!("Callback read failed: {e}"))?;

    let html = "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nConnection: close\r\n\r\n<!doctype html><html><body><h2>Authentication complete</h2><p>You can close this tab and return to renCal.</p></body></html>";
    let _ = stream.write_all(html.as_bytes()).await;
    let _ = stream.flush().await;

    let params = parse_query_params(&req_line);
    if let Some(err) = params.get("error") {
        return Err(format!("OAuth provider returned error: {err}"));
    }
    Ok(params)
}

fn open_browser_url(url: &str) -> Result<(), String> {
    std::process::Command::new("xdg-open")
        .arg(url)
        .stdin(std::process::Stdio::null())
        .stdout(std::process::Stdio::null())
        .stderr(std::process::Stdio::null())
        .spawn()
        .map(|_| ())
        .map_err(|e| format!("Failed to open browser: {e}"))
}

#[unsafe(no_mangle)]
pub extern "C" fn rencal_bridge_connect_provider(
    bridge: *mut RencalBridge,
    input_json: *const c_char,
) -> *mut c_char {
    use caldir_core::ProviderSlug;
    use caldir_core::rpc::{
        ConnectResponse, ConnectStepKind, CredentialsData, FieldType, HostedOAuthData, OAuthData,
    };

    if bridge.is_null() {
        return err_json("bridge not initialized");
    }
    let bridge = unsafe { &*bridge };
    let Some(raw) = cstr_opt(input_json) else {
        return err_json("missing input_json");
    };
    let input: ConnectProviderInput = match serde_json::from_str(&raw) {
        Ok(v) => v,
        Err(e) => return err_json(format!("invalid input_json: {e}")),
    };

    let provider = match bridge
        .caldir
        .read()
        .provider(&ProviderSlug::from(input.provider.as_str()))
        .cloned()
    {
        Ok(p) => p,
        Err(e) => return err_json(format!("{e}")),
    };

    let connect_res: Result<ConnectProviderDto, String> = bridge.rt.block_on(async {
        let listener = tokio::net::TcpListener::bind("127.0.0.1:0")
            .await
            .map_err(|e| format!("Failed to bind localhost callback: {e}"))?;
        let port = listener
            .local_addr()
            .map_err(|e| format!("Failed to read callback port: {e}"))?
            .port();
        let redirect_uri = format!("http://localhost:{port}/callback");

        let mut options = serde_json::Map::new();
        options.insert("hosted".to_string(), serde_json::Value::Bool(input.hosted));
        options.insert(
            "redirect_uri".to_string(),
            serde_json::Value::String(redirect_uri.clone()),
        );

        let mut data = serde_json::Map::new();
        for (k, v) in input.credentials {
            let trimmed = v.trim();
            if !trimmed.is_empty() {
                data.insert(k, serde_json::Value::String(trimmed.to_string()));
            }
        }

        let mut listener = Some(listener);
        loop {
            let resp = provider
                .connect(options.clone(), data)
                .await
                .map_err(|e| format!("{e}"))?;
            match resp {
                ConnectResponse::Done {
                    account_identifier,
                    calendars,
                } => {
                    let cal_configs = match calendars {
                        Some(list) => list,
                        None => {
                            let id = account_identifier.ok_or_else(|| {
                                "Provider completed without account identifier or calendars"
                                    .to_string()
                            })?;
                            provider
                                .provider_account(id)
                                .list_calendars()
                                .await
                                .map_err(|e| format!("Failed to list calendars: {e}"))?
                        }
                    };

                    let mut added_slugs = Vec::new();
                    let mut first_writable = None;
                    {
                        let guard = bridge.caldir.read();
                        let existing: Vec<CalendarConfig> =
                            list_calendar_configs_fast(&guard.config().data_dir())
                                .into_iter()
                                .filter_map(|c| c.config)
                                .collect();
                        for cfg in cal_configs {
                            let already = cfg.remote_config().is_some_and(|rc| {
                                existing.iter().any(|e| e.remote_config() == Some(rc))
                            });
                            if already {
                                continue;
                            }
                            let is_ro = cfg.read_only() == Some(true);
                            let base_slug = Calendar::base_slug_for(cfg.name());
                            let created = guard
                                .create_calendar(&base_slug, Some(cfg))
                                .map_err(|e| format!("{e}"))?;
                            if let Some(slug) = created.slug() {
                                if first_writable.is_none() && !is_ro {
                                    first_writable = Some(slug.to_string());
                                }
                                added_slugs.push(slug.to_string());
                            }
                        }
                    }

                    if let Some(def_slug) = first_writable {
                        let mut guard = bridge.caldir.write();
                        if guard.config().default_calendar_slug().is_none() {
                            let mut cfg = guard.config().clone();
                            cfg.set_default_calendar_slug(Some(def_slug));
                            let _ = guard.save_config(cfg);
                        }
                    }

                    return Ok(ConnectProviderDto {
                        status: "done".to_string(),
                        added_calendars: added_slugs.len(),
                        fields: Vec::new(),
                    });
                }
                ConnectResponse::NeedsInput {
                    step: ConnectStepKind::Credentials,
                    data: step_data,
                } => {
                    let creds: CredentialsData = serde_json::from_value(step_data)
                        .map_err(|e| format!("Invalid credential step: {e}"))?;
                    let fields = creds
                        .fields
                        .into_iter()
                        .map(|f| ConnectFieldDto {
                            id: f.id,
                            label: f.label,
                            secret: matches!(f.field_type, FieldType::Password),
                        })
                        .collect();
                    return Ok(ConnectProviderDto {
                        status: "needs_credentials".to_string(),
                        added_calendars: 0,
                        fields,
                    });
                }
                ConnectResponse::NeedsInput {
                    step: ConnectStepKind::OAuthRedirect,
                    data: step_data,
                } => {
                    let l = listener
                        .take()
                        .ok_or_else(|| "Multiple OAuth redirects not supported".to_string())?;
                    let oauth: OAuthData = serde_json::from_value(step_data)
                        .map_err(|e| format!("Invalid OAuth redirect data: {e}"))?;
                    open_browser_url(&oauth.authorization_url)?;
                    let params = await_oauth_callback(l).await?;
                    let code = params
                        .get("code")
                        .cloned()
                        .ok_or_else(|| "OAuth callback missing code".to_string())?;
                    let state = params
                        .get("state")
                        .cloned()
                        .ok_or_else(|| "OAuth callback missing state".to_string())?;
                    if state != oauth.state {
                        return Err("OAuth state mismatch".to_string());
                    }
                    let mut next = serde_json::Map::new();
                    next.insert("code".into(), serde_json::Value::String(code));
                    next.insert("state".into(), serde_json::Value::String(state));
                    next.insert(
                        "redirect_uri".into(),
                        serde_json::Value::String(redirect_uri.clone()),
                    );
                    data = next;
                }
                ConnectResponse::NeedsInput {
                    step: ConnectStepKind::HostedOAuth,
                    data: step_data,
                } => {
                    let l = listener
                        .take()
                        .ok_or_else(|| "Multiple OAuth redirects not supported".to_string())?;
                    let hosted: HostedOAuthData = serde_json::from_value(step_data)
                        .map_err(|e| format!("Invalid hosted OAuth data: {e}"))?;
                    open_browser_url(&hosted.url)?;
                    let params = await_oauth_callback(l).await?;
                    let mut next = serde_json::Map::new();
                    for (k, v) in params {
                        next.insert(k, serde_json::Value::String(v));
                    }
                    data = next;
                }
                ConnectResponse::NeedsInput {
                    step: ConnectStepKind::NeedsSetup,
                    ..
                } => {
                    return Err("Provider requires custom credentials or setup before connecting".to_string());
                }
            }
        }
    });

    match connect_res {
        Ok(dto) => ok_json(dto),
        Err(e) => err_json(e),
    }
}

#[derive(Serialize)]
struct IcsPreviewEventDto {
    uid: String,
    summary: String,
    start_date: String,
    is_all_day: bool,
    has_guests: bool,
}

#[derive(Serialize)]
struct IcsPreviewDto {
    file_name: String,
    total_count: usize,
    skipped_count: usize,
    has_guests: bool,
    events: Vec<IcsPreviewEventDto>,
}

#[derive(Serialize)]
struct IcsImportResultDto {
    imported_count: usize,
    duplicate_count: usize,
    first_date: String,
}

fn extract_vcalendar_blocks(contents: &str) -> Vec<&str> {
    let mut blocks = Vec::new();
    let mut start = None;
    let mut offset = 0;

    for line in contents.split_inclusive('\n') {
        let trimmed = line.trim_end();
        if trimmed.eq_ignore_ascii_case("BEGIN:VCALENDAR") {
            start = Some(offset);
        } else if trimmed.eq_ignore_ascii_case("END:VCALENDAR")
            && let Some(begin) = start.take()
        {
            blocks.push(&contents[begin..offset + line.len()]);
        }
        offset += line.len();
    }

    if blocks.is_empty() {
        vec![contents]
    } else {
        blocks
    }
}

fn parse_ics_file_events(path: &Path) -> Result<(String, Vec<Event>, usize), String> {
    let contents = std::fs::read_to_string(path)
        .map_err(|e| format!("Could not read {}: {e}", path.display()))?;
    let file_name = path
        .file_name()
        .map(|n| n.to_string_lossy().into_owned())
        .unwrap_or_default();

    let mut events = Vec::new();
    let mut skipped = 0usize;

    for block in extract_vcalendar_blocks(&contents) {
        let ical: icalendar::Calendar = block
            .parse()
            .map_err(|e| format!("Invalid .ics file: {e}"))?;
        for ical_ev in ical.events() {
            match Event::try_from(ical_ev) {
                Ok(ev) => events.push(ev),
                Err(_) => skipped += 1,
            }
        }
    }

    if events.is_empty() {
        return Err("No events found in this .ics file".to_string());
    }
    Ok((file_name, events, skipped))
}

#[unsafe(no_mangle)]
pub extern "C" fn rencal_bridge_preview_ics(
    bridge: *mut RencalBridge,
    path: *const c_char,
) -> *mut c_char {
    if bridge.is_null() {
        return err_json("null bridge");
    }
    let path_str = match cstr_opt(path) {
        Some(p) if !p.is_empty() => p,
        _ => return err_json("missing .ics path"),
    };
    let (file_name, events, skipped_count) = match parse_ics_file_events(Path::new(&path_str)) {
        Ok(v) => v,
        Err(e) => return err_json(e),
    };

    let mut seen_uids = HashSet::new();
    let mut preview = Vec::new();
    let mut any_guests = false;
    for ev in &events {
        let has_guests = ev.organizer.is_some() || !ev.attendees.is_empty();
        any_guests |= has_guests;
        if !seen_uids.insert(ev.uid.as_str().to_string()) {
            continue;
        }
        let (start_date, is_all_day) = match &ev.start {
            EventTime::Date(d) => (d.format("%Y-%m-%d").to_string(), true),
            other => {
                let (d, _, _) = event_time_to_local(other);
                (d.format("%Y-%m-%d").to_string(), false)
            }
        };
        if preview.len() < 12 {
            preview.push(IcsPreviewEventDto {
                uid: ev.uid.as_str().to_string(),
                summary: ev.summary.clone().unwrap_or_else(|| "(Untitled)".to_string()),
                start_date,
                is_all_day,
                has_guests,
            });
        }
    }

    ok_json(IcsPreviewDto {
        file_name,
        total_count: seen_uids.len(),
        skipped_count,
        has_guests: any_guests,
        events: preview,
    })
}

#[unsafe(no_mangle)]
pub extern "C" fn rencal_bridge_import_ics(
    bridge: *mut RencalBridge,
    path: *const c_char,
    calendar_slug: *const c_char,
) -> *mut c_char {
    if bridge.is_null() {
        return err_json("null bridge");
    }
    let bridge = unsafe { &*bridge };
    let path_str = match cstr_opt(path) {
        Some(p) if !p.is_empty() => p,
        _ => return err_json("missing .ics path"),
    };
    let slug = match cstr_opt(calendar_slug) {
        Some(s) if !s.is_empty() => s,
        _ => return err_json("missing target calendar slug"),
    };

    let (_file_name, events, _skipped) = match parse_ics_file_events(Path::new(&path_str)) {
        Ok(v) => v,
        Err(e) => return err_json(e),
    };

    let caldir = bridge.caldir.read();
    let calendar = match caldir.calendar(&slug) {
        Ok(c) => c,
        Err(e) => return err_json(format!("Calendar not found: {e}")),
    };
    if calendar.is_read_only() {
        return err_json("Target calendar is read-only");
    }

    let keep_guests = !calendar.has_remote();
    let existing_events = match calendar.events() {
        Ok(evs) => evs,
        Err(e) => return err_json(format!("Failed reading target calendar: {e}")),
    };
    let mut existing: HashSet<EventInstanceId> = existing_events
        .iter()
        .map(|ce| ce.event().event_instance_id())
        .collect();

    let mut imported_uids = HashSet::new();
    let mut duplicate_uids = HashSet::new();
    let mut first_date = String::new();

    for mut ev in events {
        let uid = ev.uid.as_str().to_string();
        if !existing.insert(ev.event_instance_id()) {
            duplicate_uids.insert(uid);
            continue;
        }
        if !keep_guests {
            ev.organizer = None;
            ev.attendees.clear();
        }
        if first_date.is_empty() {
            let (d, _, _) = event_time_to_local(&ev.start);
            first_date = d.format("%Y-%m-%d").to_string();
        }
        if let Err(e) = calendar.create_event(ev) {
            return err_json(format!("Failed to write imported event: {e}"));
        }
        imported_uids.insert(uid);
    }

    bridge.cache.mark_stale(Some(&slug));

    let duplicate_count = duplicate_uids.difference(&imported_uids).count();
    ok_json(IcsImportResultDto {
        imported_count: imported_uids.len(),
        duplicate_count,
        first_date,
    })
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

#[cfg(test)]
mod tests {
    use super::*;
    use std::os::unix::fs::PermissionsExt;
    use std::sync::atomic::{AtomicU64, Ordering};

    struct TestEnv {
        root: PathBuf,
        cal_dir: PathBuf,
        prov_dir: PathBuf,
        caldir_cfg: PathBuf,
        rencal_cfg: PathBuf,
    }

    impl TestEnv {
        fn new(label: &str) -> Self {
            static SEQ: AtomicU64 = AtomicU64::new(0);
            let n = SEQ.fetch_add(1, Ordering::Relaxed);
            let root = std::env::temp_dir().join(format!(
                "rencal_bridge_test_{}_{}_{}",
                std::process::id(),
                n,
                label
            ));
            let _ = std::fs::remove_dir_all(&root);
            let cal_dir = root.join("calendars");
            let prov_dir = root.join("providers");
            std::fs::create_dir_all(&cal_dir).unwrap();
            std::fs::create_dir_all(&prov_dir).unwrap();
            let caldir_cfg = root.join("caldir.toml");
            let rencal_cfg = root.join("rencal.toml");
            std::fs::write(
                &caldir_cfg,
                format!("calendar_dir = \"{}\"\ntime_format = \"24h\"\n", cal_dir.display()),
            )
            .unwrap();
            Self {
                root,
                cal_dir,
                prov_dir,
                caldir_cfg,
                rencal_cfg,
            }
        }

        fn write_provider(&self, slug: &str, python_body: &str) {
            let bin = self.prov_dir.join(format!("caldir-provider-{slug}"));
            let script = format!("#!/usr/bin/env python3\n{python_body}");
            std::fs::write(&bin, script).unwrap();
            let mut perms = std::fs::metadata(&bin).unwrap().permissions();
            perms.set_mode(0o755);
            std::fs::set_permissions(&bin, perms).unwrap();
        }

        fn add_remote_calendar(&self, slug: &str, provider: &str, extra_toml: &str) -> PathBuf {
            let dir = self.cal_dir.join(slug);
            let dot = dir.join(".caldir");
            std::fs::create_dir_all(&dot).unwrap();
            std::fs::write(
                dot.join("config.toml"),
                format!("name = \"{slug}\"\n[remote]\nprovider = \"{provider}\"\n{extra_toml}\n"),
            )
            .unwrap();
            dir
        }

        fn init_bridge(&self) -> Box<RencalBridge> {
            let c_cal = CString::new(self.caldir_cfg.to_string_lossy().as_ref()).unwrap();
            let c_ren = CString::new(self.rencal_cfg.to_string_lossy().as_ref()).unwrap();
            let c_prov = CString::new(self.prov_dir.to_string_lossy().as_ref()).unwrap();
            let ptr = rencal_bridge_init(c_cal.as_ptr(), c_ren.as_ptr(), c_prov.as_ptr());
            assert!(!ptr.is_null(), "bridge init failed");
            unsafe { Box::from_raw(ptr) }
        }
    }

    impl Drop for TestEnv {
        fn drop(&mut self) {
            let _ = std::fs::remove_dir_all(&self.root);
        }
    }

    #[test]
    fn sync_reports_corrupt_calendar_config_as_failure() {
        let env = TestEnv::new("corrupt_cfg");
        let dot = env.cal_dir.join("broken-cal").join(".caldir");
        std::fs::create_dir_all(&dot).unwrap();
        std::fs::write(dot.join("config.toml"), "this is = [not valid toml").unwrap();

        let bridge = env.init_bridge();
        let res = sync_calendars_impl(&bridge, None, false);
        assert_eq!(res.synced_calendars, 0);
        assert_eq!(res.changed_calendars, 0);
        assert_eq!(res.failures.len(), 1);
        assert_eq!(
            res.failures[0].calendar_slug.as_deref(),
            Some("broken-cal")
        );
    }

    #[test]
    fn sync_empty_diff_reports_zero_changed_calendars() {
        let env = TestEnv::new("empty_diff");
        env.write_provider(
            "fake",
            r#"
import json, sys
req = json.loads(sys.stdin.readline())
if req["command"] == "list_events":
    print(json.dumps({"status": "success", "data": []}))
else:
    print(json.dumps({"status": "error", "error": "unexpected command: " + req["command"]}))
"#,
        );
        env.add_remote_calendar("work", "fake", "fake_id = \"cal-1\"");

        let bridge = env.init_bridge();
        let res = sync_calendars_impl(&bridge, None, false);
        assert!(res.failures.is_empty(), "failures: {:?}", res.failures.len());
        assert_eq!(res.synced_calendars, 1);
        assert_eq!(res.changed_calendars, 0);
    }

    #[test]
    fn sync_partial_push_failure_still_marks_calendar_changed() {
        let env = TestEnv::new("partial_push");
        env.write_provider(
            "fake",
            r#"
import json, sys
req = json.loads(sys.stdin.readline())
cmd = req["command"]
if cmd == "list_events":
    print(json.dumps({"status": "success", "data": []}))
elif cmd == "create_event":
    ics = req["params"]["event"]
    if "FAIL_ME" in ics:
        print(json.dumps({"status": "error", "error": "simulated remote failure"}))
    else:
        print(json.dumps({"status": "success", "data": ics}))
else:
    print(json.dumps({"status": "success", "data": None}))
"#,
        );
        env.add_remote_calendar("work", "fake", "fake_id = \"cal-1\"");

        let bridge = env.init_bridge();
        let cal = bridge.caldir.read().calendar("work").unwrap();
        let today = Local::now().date_naive();
        let mut ok_ev = Event::new("KEEP_OK", EventTime::Date(today));
        ok_ev.end = Some(EventTime::Date(today.succ_opt().unwrap()));
        cal.create_event(ok_ev).unwrap();

        let mut bad_ev = Event::new("FAIL_ME", EventTime::Date(today));
        bad_ev.end = Some(EventTime::Date(today.succ_opt().unwrap()));
        cal.create_event(bad_ev).unwrap();

        let res = sync_calendars_impl(&bridge, None, false);
        assert_eq!(res.failures.len(), 1);
        assert_eq!(res.changed_calendars, 1);
    }

    #[test]
    fn sync_runs_calendars_concurrently_and_supports_targeted_slug_filter() {
        let env = TestEnv::new("parallel_and_targeted");
        let log_file = env.root.join("calls.log");
        env.write_provider(
            "fake",
            &format!(
                r#"
import json, sys, time
req = json.loads(sys.stdin.readline())
cal_id = req["params"].get("fake_id", "unknown")
with open({log_path:?}, "a") as f:
    f.write(cal_id + "\n")
time.sleep(0.25)
print(json.dumps({{"status": "success", "data": []}}))
"#,
                log_path = log_file.to_string_lossy()
            ),
        );
        env.add_remote_calendar("cal-a", "fake", "fake_id = \"cal-a\"");
        env.add_remote_calendar("cal-b", "fake", "fake_id = \"cal-b\"");

        let bridge = env.init_bridge();
        let t0 = Instant::now();
        let res = sync_calendars_impl(&bridge, None, false);
        let elapsed_ms = t0.elapsed().as_millis();
        assert!(res.failures.is_empty());
        assert_eq!(res.synced_calendars, 2);
        // Two 250ms remote calls run concurrently well under sequential 500ms.
        assert!(
            elapsed_ms < 460,
            "expected concurrent sync (<460ms), took {elapsed_ms}ms"
        );

        // Targeted sync must only hit cal-a.
        std::fs::write(&log_file, "").unwrap();
        let targeted = sync_calendars_impl(&bridge, Some(&["cal-a".to_string()]), false);
        assert!(targeted.failures.is_empty());
        assert_eq!(targeted.synced_calendars, 1);
        let calls = std::fs::read_to_string(&log_file).unwrap();
        assert_eq!(calls.trim(), "cal-a");
    }

    #[test]
    fn preview_and_import_ics_deduplicates_and_strips_guests_on_remote() {
        let env = TestEnv::new("ics_import");
        let ics_path = env.root.join("invite.ics");
        std::fs::write(
            &ics_path,
            "BEGIN:VCALENDAR\r\nVERSION:2.0\r\nPRODID:-//test//EN\r\n\
             BEGIN:VEVENT\r\nUID:imp-1@test\r\nDTSTAMP:20260401T000000Z\r\n\
             DTSTART:20260415T100000Z\r\nDTEND:20260415T110000Z\r\n\
             SUMMARY:Imported Meeting\r\n\
             ORGANIZER:mailto:boss@example.com\r\n\
             ATTENDEE:mailto:guest@example.com\r\n\
             END:VEVENT\r\nEND:VCALENDAR\r\n",
        )
        .unwrap();

        // Create both a local calendar and a remote calendar.
        let local_dir = env.cal_dir.join("local");
        std::fs::create_dir_all(local_dir.join(".caldir")).unwrap();
        std::fs::write(local_dir.join(".caldir/config.toml"), "name = \"Local\"\n").unwrap();
        env.add_remote_calendar("remote", "google", "google_account = \"me@example.com\"");

        let mut bridge = env.init_bridge();
        let path_c = CString::new(ics_path.to_string_lossy().as_ref()).unwrap();
        let raw_preview = rencal_bridge_preview_ics(&mut *bridge, path_c.as_ptr());
        let preview_str = unsafe { CStr::from_ptr(raw_preview) }.to_str().unwrap().to_string();
        rencal_bridge_free_string(raw_preview);
        let preview_val: serde_json::Value = serde_json::from_str(&preview_str).unwrap();
        assert_eq!(preview_val["ok"], true);
        assert_eq!(preview_val["data"]["total_count"], 1);
        assert_eq!(preview_val["data"]["has_guests"], true);

        // Import into local keeps guests and skips duplicate on second run.
        let local_c = CString::new("local").unwrap();
        let raw1 = rencal_bridge_import_ics(&mut *bridge, path_c.as_ptr(), local_c.as_ptr());
        let res1: serde_json::Value =
            serde_json::from_str(unsafe { CStr::from_ptr(raw1) }.to_str().unwrap()).unwrap();
        rencal_bridge_free_string(raw1);
        assert_eq!(res1["data"]["imported_count"], 1);
        assert_eq!(res1["data"]["duplicate_count"], 0);

        let raw2 = rencal_bridge_import_ics(&mut *bridge, path_c.as_ptr(), local_c.as_ptr());
        let res2: serde_json::Value =
            serde_json::from_str(unsafe { CStr::from_ptr(raw2) }.to_str().unwrap()).unwrap();
        rencal_bridge_free_string(raw2);
        assert_eq!(res2["data"]["imported_count"], 0);
        assert_eq!(res2["data"]["duplicate_count"], 1);
        let local_evs = bridge.caldir.read().calendar("local").unwrap().events().unwrap();
        assert_eq!(local_evs[0].event().attendees.len(), 1);

        // Import into remote strips guests.
        let remote_c = CString::new("remote").unwrap();
        let raw3 = rencal_bridge_import_ics(&mut *bridge, path_c.as_ptr(), remote_c.as_ptr());
        let res3: serde_json::Value =
            serde_json::from_str(unsafe { CStr::from_ptr(raw3) }.to_str().unwrap()).unwrap();
        rencal_bridge_free_string(raw3);
        assert_eq!(res3["data"]["imported_count"], 1);
        let remote_evs = bridge.caldir.read().calendar("remote").unwrap().events().unwrap();
        assert!(remote_evs[0].event().organizer.is_none());
        assert!(remote_evs[0].event().attendees.is_empty());
    }

    #[test]
    fn google_event_color_overrides_calendar_color_when_present() {
        let mut ev = Event::new(
            "Colored",
            EventTime::Date(NaiveDate::from_ymd_opt(2026, 12, 16).unwrap()),
        );
        let base = to_event_dto(&ev, "work", "#63da38", None, false, false, None, true);
        assert_eq!(base.color, "#63da38");

        ev.x_properties
            .push(caldir_core::XProperty::new("X-GOOGLE-COLOR-ID", "11"));
        let overridden = to_event_dto(&ev, "work", "#63da38", None, false, false, None, true);
        assert_eq!(overridden.color, "#d50000");
        assert_eq!(overridden.event_color, "#d50000");

        // Writing & clearing Google event color via apply_google_event_color.
        apply_google_event_color(&mut ev, Some("#F6BF26"), true);
        assert_eq!(ev.x_property("X-GOOGLE-COLOR-ID"), Some("5"));

        apply_google_event_color(&mut ev, Some(""), true);
        assert_eq!(ev.x_property("X-GOOGLE-COLOR-ID"), None);

        // Non-Google calendar strips any event color.
        apply_google_event_color(&mut ev, Some("#d50000"), true);
        assert_eq!(ev.x_property("X-GOOGLE-COLOR-ID"), Some("11"));
        apply_google_event_color(&mut ev, Some("#d50000"), false);
        assert_eq!(ev.x_property("X-GOOGLE-COLOR-ID"), None);
    }

    #[test]
    fn config_flags_stay_non_colliding_with_upstream_rencal_and_caldir() {
        let env = TestEnv::new("config_compat");
        let rencal_cfg = env.root.join("rencal.toml");
        std::fs::write(
            &rencal_cfg,
            "notifications_enabled = false\n\
             auto_sync_enabled = true\n\
             first_day_of_week = \"monday\"\n\
             show_week_numbers = false\n\
             extra_time_zones = [\"America/New_York\"]\n\
             \n\
             [theme]\n\
             mode = \"single\"\n\
             single = \"nord\"\n\
             \n\
             [groups]\n\
             Work = [\"work\"]\n",
        )
        .unwrap();

        let cal_c = CString::new(env.caldir_cfg.to_string_lossy().as_ref()).unwrap();
        let ren_c = CString::new(rencal_cfg.to_string_lossy().as_ref()).unwrap();
        let raw_bridge = rencal_bridge_init(cal_c.as_ptr(), ren_c.as_ptr(), std::ptr::null());
        assert!(!raw_bridge.is_null());

        let day_c = CString::new("day").unwrap();
        rencal_bridge_free_string(rencal_bridge_set_default_view(raw_bridge, day_c.as_ptr()));
        rencal_bridge_free_string(rencal_bridge_set_default_reminder(raw_bridge, 15));

        // Check rencal.toml preserves upstream fields and keeps Qt-only keys under [qt].
        let raw_toml = std::fs::read_to_string(&rencal_cfg).unwrap();
        let parsed: toml::Table = toml::from_str(&raw_toml).unwrap();
        assert_eq!(parsed["notifications_enabled"].as_bool(), Some(false));
        assert_eq!(
            parsed["theme"].as_table().unwrap()["single"].as_str(),
            Some("nord")
        );
        assert!(parsed.get("default_view").is_none());
        assert!(parsed.get("default_reminder_minutes").is_none());
        assert_eq!(
            parsed["qt"].as_table().unwrap()["default_view"].as_str(),
            Some("day")
        );

        // Check caldir.toml received native default_reminders.
        let caldir_toml = std::fs::read_to_string(&env.caldir_cfg).unwrap();
        assert!(caldir_toml.contains("default_reminders"));

        // Turning reminders off (-1) clears caldir default_reminders and persists via [qt].
        rencal_bridge_free_string(rencal_bridge_set_default_reminder(raw_bridge, -1));
        let snap_raw = rencal_bridge_get_snapshot(raw_bridge);
        let snap: serde_json::Value =
            serde_json::from_str(unsafe { CStr::from_ptr(snap_raw) }.to_str().unwrap()).unwrap();
        rencal_bridge_free_string(snap_raw);
        assert_eq!(snap["data"]["default_view"], "day");
        assert_eq!(snap["data"]["default_reminder_minutes"], -1);

        rencal_bridge_destroy(raw_bridge);
    }
}
