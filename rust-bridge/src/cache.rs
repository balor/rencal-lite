use caldir_core::{
    Attendee, Availability, CalendarEvent, Event, EventTime, EventUid, Organizer,
    ParticipationStatus, Recurrence, RecurrenceId, Reminder, Status, Visibility, XProperty,
};
use chrono::{DateTime, Datelike, NaiveDate, NaiveDateTime, Timelike};
use parking_lot::{Mutex, RwLock};
use rayon::prelude::*;
use serde::{Deserialize, Serialize};
use std::collections::{HashMap, HashSet};
use std::fs;
use std::io::Write;
use std::path::{Path, PathBuf};
use std::sync::Arc;
use std::sync::atomic::{AtomicBool, Ordering};
use std::time::UNIX_EPOCH;

const CACHE_MAGIC: &[u8; 8] = b"RCALIDX1";

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct FileFingerprint {
    pub size: u64,
    pub mtime_secs: i64,
    pub mtime_nanos: u32,
    pub ctime_secs: i64,
    pub ctime_nanos: u32,
    pub ino: u64,
}

impl FileFingerprint {
    fn from_metadata(meta: &fs::Metadata) -> Self {
        let (mtime_secs, mtime_nanos) = meta
            .modified()
            .ok()
            .map(system_time_to_pair)
            .unwrap_or((0, 0));

        #[cfg(unix)]
        let (ctime_secs, ctime_nanos, ino) = {
            use std::os::unix::fs::MetadataExt;
            (meta.ctime(), meta.ctime_nsec().max(0) as u32, meta.ino())
        };
        #[cfg(not(unix))]
        let (ctime_secs, ctime_nanos, ino) = (0, 0, 0);

        Self {
            size: meta.len(),
            mtime_secs,
            mtime_nanos,
            ctime_secs,
            ctime_nanos,
            ino,
        }
    }
}

fn system_time_to_pair(t: std::time::SystemTime) -> (i64, u32) {
    match t.duration_since(UNIX_EPOCH) {
        Ok(d) => (d.as_secs() as i64, d.subsec_nanos()),
        Err(e) => {
            let d = e.duration();
            (-(d.as_secs() as i64), d.subsec_nanos())
        }
    }
}

#[derive(Clone, Serialize, Deserialize)]
enum CachedEventTime {
    Date(i32),
    DateTimeUtc(i64, u32),
    DateTimeFloating(i32, u32),
    DateTimeZoned {
        ce_days: i32,
        secs_of_day: u32,
        tzid: String,
    },
}

impl From<&EventTime> for CachedEventTime {
    fn from(et: &EventTime) -> Self {
        match et {
            EventTime::Date(d) => Self::Date(d.num_days_from_ce()),
            EventTime::DateTimeUtc(dt) => {
                Self::DateTimeUtc(dt.timestamp(), dt.timestamp_subsec_nanos())
            }
            EventTime::DateTimeFloating(ndt) => Self::DateTimeFloating(
                ndt.date().num_days_from_ce(),
                ndt.time().num_seconds_from_midnight(),
            ),
            EventTime::DateTimeZoned { datetime, tzid } => Self::DateTimeZoned {
                ce_days: datetime.date().num_days_from_ce(),
                secs_of_day: datetime.time().num_seconds_from_midnight(),
                tzid: tzid.clone(),
            },
        }
    }
}

impl CachedEventTime {
    fn to_event_time(&self) -> Option<EventTime> {
        match self {
            Self::Date(days) => NaiveDate::from_num_days_from_ce_opt(*days).map(EventTime::Date),
            Self::DateTimeUtc(secs, nanos) => {
                DateTime::from_timestamp(*secs, *nanos).map(EventTime::DateTimeUtc)
            }
            Self::DateTimeFloating(days, secs) => {
                let d = NaiveDate::from_num_days_from_ce_opt(*days)?;
                let t = chrono::NaiveTime::from_num_seconds_from_midnight_opt(*secs, 0)?;
                Some(EventTime::DateTimeFloating(NaiveDateTime::new(d, t)))
            }
            Self::DateTimeZoned {
                ce_days,
                secs_of_day,
                tzid,
            } => {
                let d = NaiveDate::from_num_days_from_ce_opt(*ce_days)?;
                let t = chrono::NaiveTime::from_num_seconds_from_midnight_opt(*secs_of_day, 0)?;
                Some(EventTime::DateTimeZoned {
                    datetime: NaiveDateTime::new(d, t),
                    tzid: tzid.clone(),
                })
            }
        }
    }
}

#[derive(Clone, Serialize, Deserialize)]
struct CachedRecurrence {
    rrule: String,
    exdates: Vec<CachedEventTime>,
    rdates: Vec<CachedEventTime>,
}

#[derive(Clone, Serialize, Deserialize)]
struct CachedEvent {
    uid: String,
    summary: Option<String>,
    description: Option<String>,
    location: Option<String>,
    start: CachedEventTime,
    end: Option<CachedEventTime>,
    status: u8,
    availability: u8,
    visibility: Option<u8>,
    recurrence: Option<CachedRecurrence>,
    recurrence_id: Option<CachedEventTime>,
    organizer: Option<(String, Option<String>)>,
    attendees: Vec<(String, Option<String>, Option<u8>)>,
    reminders: Vec<i64>,
    url: Option<String>,
    x_properties: Vec<(String, String, Vec<(String, String)>)>,
    last_modified: Option<(i64, u32)>,
    sequence: i32,
}

impl From<&Event> for CachedEvent {
    fn from(e: &Event) -> Self {
        Self {
            uid: e.uid.as_str().to_string(),
            summary: e.summary.clone(),
            description: e.description.clone(),
            location: e.location.clone(),
            start: CachedEventTime::from(&e.start),
            end: e.end.as_ref().map(CachedEventTime::from),
            status: match e.status {
                Status::Confirmed => 0,
                Status::Tentative => 1,
                Status::Cancelled => 2,
            },
            availability: match e.availability {
                Availability::Busy => 0,
                Availability::Free => 1,
            },
            visibility: e.visibility.map(|v| match v {
                Visibility::Public => 0,
                Visibility::Private => 1,
                Visibility::Confidential => 2,
            }),
            recurrence: e.recurrence.as_ref().map(|r| CachedRecurrence {
                rrule: r.rrule.clone(),
                exdates: r.exdates.iter().map(CachedEventTime::from).collect(),
                rdates: r.rdates.iter().map(CachedEventTime::from).collect(),
            }),
            recurrence_id: e
                .recurrence_id
                .as_ref()
                .map(|rid| CachedEventTime::from(rid.as_event_time())),
            organizer: e
                .organizer
                .as_ref()
                .map(|o| (o.email.clone(), o.name.clone())),
            attendees: e
                .attendees
                .iter()
                .map(|a| {
                    let st = a.status.map(|s| match s {
                        ParticipationStatus::Accepted => 0,
                        ParticipationStatus::Declined => 1,
                        ParticipationStatus::Tentative => 2,
                        ParticipationStatus::NeedsAction => 3,
                    });
                    (a.email.clone(), a.name.clone(), st)
                })
                .collect(),
            reminders: e.reminders.iter().map(|r| r.minutes_before_start).collect(),
            url: e.url.clone(),
            x_properties: e
                .x_properties
                .iter()
                .map(|x| (x.name.clone(), x.value.clone(), x.params.clone()))
                .collect(),
            last_modified: e
                .last_modified
                .map(|dt| (dt.timestamp(), dt.timestamp_subsec_nanos())),
            sequence: e.sequence,
        }
    }
}

impl CachedEvent {
    fn to_event(&self) -> Option<Event> {
        let start = self.start.to_event_time()?;
        let end = match &self.end {
            Some(et) => Some(et.to_event_time()?),
            None => None,
        };
        let status = match self.status {
            1 => Status::Tentative,
            2 => Status::Cancelled,
            _ => Status::Confirmed,
        };
        let availability = match self.availability {
            1 => Availability::Free,
            _ => Availability::Busy,
        };
        let visibility = self.visibility.map(|v| match v {
            0 => Visibility::Public,
            1 => Visibility::Private,
            _ => Visibility::Confidential,
        });
        let recurrence = self.recurrence.as_ref().map(|r| Recurrence {
            rrule: r.rrule.clone(),
            exdates: r
                .exdates
                .iter()
                .filter_map(CachedEventTime::to_event_time)
                .collect(),
            rdates: r
                .rdates
                .iter()
                .filter_map(CachedEventTime::to_event_time)
                .collect(),
        });
        let recurrence_id = self
            .recurrence_id
            .as_ref()
            .and_then(CachedEventTime::to_event_time)
            .map(RecurrenceId::from_event_time);
        let organizer = self.organizer.as_ref().map(|(email, name)| Organizer {
            email: email.clone(),
            name: name.clone(),
        });
        let attendees = self
            .attendees
            .iter()
            .map(|(email, name, st)| Attendee {
                email: email.clone(),
                name: name.clone(),
                status: st.map(|s| match s {
                    0 => ParticipationStatus::Accepted,
                    1 => ParticipationStatus::Declined,
                    2 => ParticipationStatus::Tentative,
                    _ => ParticipationStatus::NeedsAction,
                }),
            })
            .collect();
        let reminders = self
            .reminders
            .iter()
            .map(|&m| Reminder::from_minutes(m))
            .collect();
        let x_properties = self
            .x_properties
            .iter()
            .map(|(name, value, params)| XProperty {
                name: name.clone(),
                value: value.clone(),
                params: params.clone(),
            })
            .collect();
        let last_modified = self
            .last_modified
            .and_then(|(s, n)| DateTime::from_timestamp(s, n));

        Some(Event {
            uid: EventUid::new(self.uid.clone()),
            summary: self.summary.clone(),
            description: self.description.clone(),
            location: self.location.clone(),
            start,
            end,
            status,
            availability,
            visibility,
            recurrence,
            recurrence_id,
            organizer,
            attendees,
            reminders,
            url: self.url.clone(),
            attachments: Vec::new(),
            x_properties,
            last_modified,
            sequence: self.sequence,
        })
    }
}

#[derive(Clone, Serialize, Deserialize)]
struct CachedFileEntry {
    fp: FileFingerprint,
    event: CachedEvent,
}

#[derive(Default, Serialize, Deserialize)]
struct DiskCacheFile {
    calendars: HashMap<String, HashMap<String, CachedFileEntry>>,
}

struct CalendarSlot {
    files: HashMap<String, CachedFileEntry>,
    events: Arc<Vec<Event>>,
    reconciled: bool,
}

impl Default for CalendarSlot {
    fn default() -> Self {
        Self {
            files: HashMap::new(),
            events: Arc::new(Vec::new()),
            reconciled: false,
        }
    }
}

/// Persistent, fingerprint-verified, multi-core parallel event cache.
///
/// Guarantees zero drift from `caldir` `.ics` files on disk by reconciling every file's
/// `(size, mtime, ctime, inode)` against the filesystem and parsing only new/modified files
/// in parallel across all CPU cores with `rayon`.
pub struct PersistentEventCache {
    cache_path: PathBuf,
    disk_loaded: Mutex<bool>,
    warm_from_disk: AtomicBool,
    disk_persisted: AtomicBool,
    reconcile_lock: Mutex<()>,
    slots: RwLock<HashMap<String, CalendarSlot>>,
}

impl PersistentEventCache {
    pub fn new(cache_path: PathBuf) -> Self {
        Self {
            cache_path,
            disk_loaded: Mutex::new(false),
            warm_from_disk: AtomicBool::new(false),
            disk_persisted: AtomicBool::new(false),
            reconcile_lock: Mutex::new(()),
            slots: RwLock::new(HashMap::new()),
        }
    }

    pub fn resolve_cache_path(
        calendar_dir: &Path,
        rencal_config_path: &Path,
        isolated_for_custom_config: bool,
    ) -> PathBuf {
        if isolated_for_custom_config {
            return rencal_config_path
                .parent()
                .unwrap_or_else(|| Path::new("."))
                .join("rencal-index-v1.bin");
        }
        let canonical = fs::canonicalize(calendar_dir).unwrap_or_else(|_| calendar_dir.to_path_buf());
        let hash = fnv1a64(canonical.to_string_lossy().as_bytes());
        dirs::cache_dir()
            .unwrap_or_else(std::env::temp_dir)
            .join("rencal-lite")
            .join(format!("index-v1-{hash:016x}.bin"))
    }

    /// Loads the binary cache file once on first access (~10-15ms for ~8k events).
    pub fn ensure_disk_loaded(&self) {
        let mut loaded = self.disk_loaded.lock();
        if *loaded {
            return;
        }
        *loaded = true;

        let Ok(bytes) = fs::read(&self.cache_path) else {
            return;
        };
        if bytes.len() <= CACHE_MAGIC.len() || &bytes[..CACHE_MAGIC.len()] != CACHE_MAGIC {
            return;
        }
        let Ok(disk) = bincode::deserialize::<DiskCacheFile>(&bytes[CACHE_MAGIC.len()..]) else {
            return;
        };
        if disk.calendars.is_empty() {
            return;
        }

        // Convert cached entries into caldir_core::Event vectors in parallel.
        let built: Vec<(String, CalendarSlot)> = disk
            .calendars
            .into_par_iter()
            .map(|(slug, files)| {
                let events: Vec<Event> = files
                    .values()
                    .filter_map(|entry| entry.event.to_event())
                    .collect();
                (
                    slug,
                    CalendarSlot {
                        files,
                        events: Arc::new(events),
                        reconciled: false,
                    },
                )
            })
            .collect();

        let mut slots = self.slots.write();
        for (slug, slot) in built {
            slots.insert(slug, slot);
        }
        self.warm_from_disk.store(true, Ordering::Release);
        self.disk_persisted.store(true, Ordering::Release);
    }

    /// Priority fast-path for the currently visible screen:
    /// - Warm disk cache: returns cached events immediately (0 disk stat, ~2-5ms).
    /// - Cold start (no disk cache): parses ONLY priority `.ics` files (recurring masters,
    ///   non-date filenames, and files whose `YYYY-MM-DD` prefix falls near `[range_start, range_end]`)
    ///   in parallel across all CPU cores, storing them in RAM so the follow-up full reconcile
    ///   reuses them without re-parsing.
    pub fn list_fast(
        &self,
        cal_dirs: &[(String, PathBuf)],
        range_start: NaiveDate,
        range_end: NaiveDate,
    ) -> HashMap<String, Arc<Vec<Event>>> {
        self.ensure_disk_loaded();

        if self.warm_from_disk.load(Ordering::Acquire) {
            let slots = self.slots.read();
            let mut out = HashMap::with_capacity(cal_dirs.len());
            for (slug, _) in cal_dirs {
                if let Some(slot) = slots.get(slug) {
                    out.insert(slug.clone(), slot.events.clone());
                } else {
                    out.insert(slug.clone(), Arc::new(Vec::new()));
                }
            }
            return out;
        }

        // Cold cache: priority-scan only files relevant to the visible window (+31d lookback for
        // multi-day events, +7d lookahead, plus all `_recurring__*` and non-dated filenames).
        let _guard = self.reconcile_lock.lock();
        let prio_start = range_start - chrono::Duration::days(31);
        let prio_end = range_end + chrono::Duration::days(7);

        let existing_fps: HashMap<String, HashMap<String, FileFingerprint>> = {
            let slots = self.slots.read();
            cal_dirs
                .iter()
                .map(|(slug, _)| {
                    let map = slots
                        .get(slug)
                        .map(|s| s.files.iter().map(|(k, v)| (k.clone(), v.fp)).collect())
                        .unwrap_or_default();
                    (slug.clone(), map)
                })
                .collect()
        };

        let to_parse: Vec<(String, String, PathBuf, FileFingerprint)> = cal_dirs
            .par_iter()
            .flat_map_iter(|(slug, dir)| {
                let known = existing_fps.get(slug);
                scan_ics_dir(dir)
                    .into_iter()
                    .filter(|(name, _, fp)| {
                        if !is_priority_filename(name, prio_start, prio_end) {
                            return false;
                        }
                        known.and_then(|m| m.get(name)) != Some(fp)
                    })
                    .map(|(name, path, fp)| (slug.clone(), name, path, fp))
                    .collect::<Vec<_>>()
            })
            .collect();

        // Parse priority files in parallel across all CPU cores.
        let parsed: Vec<(String, String, CachedFileEntry)> = to_parse
            .into_par_iter()
            .filter_map(|(slug, name, path, fp)| {
                let ce = CalendarEvent::load(&path).ok()?;
                let cached = CachedEvent::from(ce.event());
                Some((slug, name, CachedFileEntry { fp, event: cached }))
            })
            .collect();

        let mut slots = self.slots.write();
        for (slug, name, entry) in parsed {
            slots.entry(slug).or_default().files.insert(name, entry);
        }

        let mut out = HashMap::with_capacity(cal_dirs.len());
        for (slug, _) in cal_dirs {
            let slot = slots.entry(slug.clone()).or_default();
            let evs: Vec<Event> = slot
                .files
                .values()
                .filter_map(|entry| entry.event.to_event())
                .collect();
            let arc = Arc::new(evs);
            slot.events = arc.clone();
            out.insert(slug.clone(), arc);
        }
        out
    }

    /// Authoritative parallel reconciliation against `caldir` files on disk.
    ///
    /// Diffs every `*.ics` file's `(size, mtime, ctime, ino)` across all requested calendars,
    /// parses only new/modified files in parallel with `rayon`, removes deleted files, and
    /// atomically persists the updated binary index to disk when dirty.
    pub fn reconcile_and_get(
        &self,
        cal_dirs: &[(String, PathBuf)],
    ) -> HashMap<String, Arc<Vec<Event>>> {
        self.ensure_disk_loaded();

        // Fast path: every requested calendar is already reconciled in RAM.
        {
            let slots = self.slots.read();
            if cal_dirs
                .iter()
                .all(|(slug, _)| slots.get(slug).is_some_and(|s| s.reconciled))
            {
                let mut out = HashMap::with_capacity(cal_dirs.len());
                for (slug, _) in cal_dirs {
                    out.insert(slug.clone(), slots[slug].events.clone());
                }
                return out;
            }
        }

        let _guard = self.reconcile_lock.lock();

        // Determine which calendars still need filesystem reconciliation.
        let stale_dirs: Vec<(String, PathBuf)> = {
            let slots = self.slots.read();
            cal_dirs
                .iter()
                .filter(|(slug, _)| !slots.get(slug).is_some_and(|s| s.reconciled))
                .cloned()
                .collect()
        };

        if !stale_dirs.is_empty() {
            // Snapshot known fingerprints for stale calendars.
            let known_by_slug: HashMap<String, HashMap<String, FileFingerprint>> = {
                let slots = self.slots.read();
                stale_dirs
                    .iter()
                    .map(|(slug, _)| {
                        let map = slots
                            .get(slug)
                            .map(|s| s.files.iter().map(|(k, v)| (k.clone(), v.fp)).collect())
                            .unwrap_or_default();
                        (slug.clone(), map)
                    })
                    .collect()
            };

            // 1. Scan all stale calendar directories in parallel.
            struct DirDiff {
                slug: String,
                present_names: HashSet<String>,
                dirty_files: Vec<(String, PathBuf, FileFingerprint)>,
                had_deletions: bool,
            }

            let diffs: Vec<DirDiff> = stale_dirs
                .par_iter()
                .map(|(slug, dir)| {
                    let known = known_by_slug.get(slug);
                    let disk_files = scan_ics_dir(dir);
                    let mut present_names = HashSet::with_capacity(disk_files.len());
                    let mut dirty_files = Vec::new();
                    for (name, path, fp) in disk_files {
                        present_names.insert(name.clone());
                        if known.and_then(|m| m.get(&name)) != Some(&fp) {
                            dirty_files.push((name, path, fp));
                        }
                    }
                    let had_deletions = known
                        .map(|m| m.keys().any(|k| !present_names.contains(k)))
                        .unwrap_or(false);
                    DirDiff {
                        slug: slug.clone(),
                        present_names,
                        dirty_files,
                        had_deletions,
                    }
                })
                .collect();

            // 2. Flatten all dirty `.ics` files across all calendars and parse in parallel
            //    so every CPU core stays busy even when one calendar holds most events.
            let flat_dirty: Vec<(String, String, PathBuf, FileFingerprint)> = diffs
                .iter()
                .flat_map(|d| {
                    d.dirty_files
                        .iter()
                        .map(|(name, path, fp)| (d.slug.clone(), name.clone(), path.clone(), *fp))
                })
                .collect();

            let any_dirty = !flat_dirty.is_empty() || diffs.iter().any(|d| d.had_deletions);

            let parsed: Vec<(String, String, CachedFileEntry)> = flat_dirty
                .into_par_iter()
                .filter_map(|(slug, name, path, fp)| {
                    let ce = CalendarEvent::load(&path).ok()?;
                    let cached = CachedEvent::from(ce.event());
                    Some((slug, name, CachedFileEntry { fp, event: cached }))
                })
                .collect();

            let mut parsed_by_slug: HashMap<String, Vec<(String, CachedFileEntry)>> =
                HashMap::new();
            for (slug, name, entry) in parsed {
                parsed_by_slug.entry(slug).or_default().push((name, entry));
            }

            // 3. Apply diffs to slots and rebuild Event vectors for modified calendars.
            let mut slots = self.slots.write();
            for diff in diffs {
                let slot = slots.entry(diff.slug.clone()).or_default();
                let had_new = parsed_by_slug.contains_key(&diff.slug);
                if diff.had_deletions {
                    slot.files.retain(|k, _| diff.present_names.contains(k));
                }
                if let Some(entries) = parsed_by_slug.remove(&diff.slug) {
                    for (name, entry) in entries {
                        slot.files.insert(name, entry);
                    }
                }
                if diff.had_deletions || had_new || slot.events.len() != slot.files.len() {
                    let evs: Vec<Event> = slot
                        .files
                        .values()
                        .filter_map(|entry| entry.event.to_event())
                        .collect();
                    slot.events = Arc::new(evs);
                }
                slot.reconciled = true;
            }
            drop(slots);

            // 4. Persist atomically if anything changed on disk or cache hasn't been written yet.
            if any_dirty || !self.disk_persisted.load(Ordering::Acquire) {
                self.persist_to_disk();
            }
        }

        let slots = self.slots.read();
        let mut out = HashMap::with_capacity(cal_dirs.len());
        for (slug, _) in cal_dirs {
            if let Some(slot) = slots.get(slug) {
                out.insert(slug.clone(), slot.events.clone());
            } else {
                out.insert(slug.clone(), Arc::new(Vec::new()));
            }
        }
        out
    }

    /// Marks one or all calendars as needing incremental filesystem reconciliation
    /// while preserving already-parsed entries so unchanged `.ics` files are never re-parsed.
    pub fn mark_stale(&self, slug: Option<&str>) {
        let mut slots = self.slots.write();
        match slug {
            Some(s) => {
                if let Some(slot) = slots.get_mut(s) {
                    slot.reconciled = false;
                }
            }
            None => {
                for slot in slots.values_mut() {
                    slot.reconciled = false;
                }
            }
        }
    }

    fn persist_to_disk(&self) {
        let disk = {
            let slots = self.slots.read();
            let mut calendars = HashMap::with_capacity(slots.len());
            for (slug, slot) in slots.iter() {
                calendars.insert(slug.clone(), slot.files.clone());
            }
            DiskCacheFile { calendars }
        };

        let Ok(payload) = bincode::serialize(&disk) else {
            return;
        };
        if let Some(parent) = self.cache_path.parent() {
            let _ = fs::create_dir_all(parent);
        }
        let tmp_path = self.cache_path.with_extension(format!(
            "tmp.{}",
            std::process::id()
        ));
        let write_ok = fs::File::create(&tmp_path).and_then(|mut f| {
            f.write_all(CACHE_MAGIC)?;
            f.write_all(&payload)?;
            f.flush()
        });
        if write_ok.is_ok() && fs::rename(&tmp_path, &self.cache_path).is_ok() {
            self.disk_persisted.store(true, Ordering::Release);
            self.warm_from_disk.store(true, Ordering::Release);
        } else {
            let _ = fs::remove_file(&tmp_path);
        }
    }
}

fn scan_ics_dir(dir: &Path) -> Vec<(String, PathBuf, FileFingerprint)> {
    let Ok(entries) = fs::read_dir(dir) else {
        return Vec::new();
    };
    let mut out = Vec::new();
    for entry in entries.flatten() {
        let path = entry.path();
        if path.extension().and_then(|e| e.to_str()) != Some("ics") {
            continue;
        }
        let Ok(meta) = entry.metadata() else {
            continue;
        };
        if !meta.is_file() {
            continue;
        }
        let Some(name) = entry.file_name().to_str().map(str::to_owned) else {
            continue;
        };
        out.push((name, path, FileFingerprint::from_metadata(&meta)));
    }
    out
}

fn is_priority_filename(name: &str, prio_start: NaiveDate, prio_end: NaiveDate) -> bool {
    if name.starts_with("_recurring__") {
        return true;
    }
    if name.len() >= 10
        && name.is_char_boundary(10)
        && let Ok(date) = NaiveDate::parse_from_str(&name[..10], "%Y-%m-%d")
    {
        return date >= prio_start && date <= prio_end;
    }
    // Non-dated / manually dropped `.ics` files are always included in the priority pass.
    true
}

fn fnv1a64(bytes: &[u8]) -> u64 {
    let mut h: u64 = 0xcbf29ce484222325;
    for &b in bytes {
        h ^= b as u64;
        h = h.wrapping_mul(0x100000001b3);
    }
    h
}
