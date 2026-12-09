(function () {
  const API = "/x/timeline.cgi";
  const VIDEO = "/x/video.cgi?path=";
  const DAY_MS = 86400000;
  const SEGMENT_MS = 60000;
  const ZOOM_LEVELS = [DAY_MS, 6 * 3600000, 2 * 3600000, 3600000, 15 * 60000, 5 * 60000];
  const ZOOM_LABELS = ["24h", "6h", "2h", "1h", "15m", "5m"];

  const dayEl = document.getElementById("timelineDay");
  const emptyEl = document.getElementById("timelineEmpty");
  const dateEl = document.getElementById("timelineDate");
  const tzEl = document.getElementById("timelineTz");
  const summaryEl = document.getElementById("timelineSummary");
  const clockEl = document.getElementById("timelineClock");
  const refreshEl = document.getElementById("timelineRefresh");
  const player = document.getElementById("player");
  const playerLabel = document.getElementById("playerLabel");
  const zoomInEl = document.getElementById("timelineZoomIn");
  const zoomOutEl = document.getElementById("timelineZoomOut");
  const zoomFitEl = document.getElementById("timelineFit");
  const zoomLabelEl = document.getElementById("timelineZoomLabel");

  let offset = -new Date().getTimezoneOffset() * 60;
  let segments = [];
  let selected = null;
  let advanceState = "idle";
  let objectUrl = "";
  let loadToken = 0;
  let scrubbing = false;
  let scrubTarget = 0;
  let suppressClickUntil = 0;
  let zoomIndex = 0;
  let viewStart = 0;
  let viewDuration = DAY_MS;
  let panning = false;
  let panStartX = 0;
  let panStartView = 0;
  const playhead = document.createElement("div");
  playhead.className = "timeline-playhead";
  dayEl.appendChild(playhead);

  function pad(n) { return String(n).padStart(2, "0"); }

  function localDateKey(utcMs) {
    return new Date(utcMs + offset * 1000).toISOString().slice(0, 10);
  }

  function fmtTime(utcMs) {
    const d = new Date(utcMs + offset * 1000);
    return `${pad(d.getUTCHours())}:${pad(d.getUTCMinutes())}:${pad(d.getUTCSeconds())}`;
  }

  function fmtOffset(seconds) {
    const sign = seconds < 0 ? "-" : "+";
    const abs = Math.abs(seconds);
    const h = Math.floor(abs / 3600);
    const m = Math.floor((abs % 3600) / 60);
    return `UTC${sign}${pad(h)}:${pad(m)}`;
  }

  function startOfLocalDay(key) {
    const [y, m, d] = key.split("-").map(Number);
    return Date.UTC(y, m - 1, d) - offset * 1000;
  }

  function setEmpty(show) {
    emptyEl.style.display = show ? "grid" : "none";
  }

  function makeTzOptions() {
    tzEl.innerHTML = "";
    for (let value = -12 * 3600; value <= 14 * 3600; value += 900) {
      const opt = document.createElement("option");
      opt.value = String(value);
      opt.textContent = fmtOffset(value);
      tzEl.appendChild(opt);
    }
    tzEl.value = String(offset);
  }

  function parseSegment(s) {
    const [y, m, d] = s.date.split("-").map(Number);
    const [hh, mm, ss] = s.time.split("-").map(Number);
    const start = Date.UTC(y, m - 1, d, hh, mm, ss);
    return { ...s, start, end: start + SEGMENT_MS };
  }
  function updateZoomLabel() {
    zoomLabelEl.textContent = ZOOM_LABELS[zoomIndex] || ZOOM_LABELS[0];
  }

  function clampView() {
    const dayStart = startOfLocalDay(dateEl.value);
    const maxStart = dayStart + DAY_MS - viewDuration;
    viewStart = Math.max(dayStart, Math.min(viewStart, maxStart));
  }

  function fitDay() {
    if (!dateEl.value) return;
    zoomIndex = 0;
    viewDuration = DAY_MS;
    viewStart = startOfLocalDay(dateEl.value);
    updateZoomLabel();
  }

  function currentPlayTime() {
    if (selected) return selected.start + (player.currentTime || 0) * 1000;
    const center = viewStart + viewDuration / 2;
    let nearest = null;
    let nearestDistance = Infinity;
    for (const s of segments) {
      const mid = (s.start + s.end) / 2;
      const distance = Math.abs(mid - center);
      if (distance < nearestDistance) {
        nearest = s;
        nearestDistance = distance;
      }
    }
    return nearest ? (nearest.start + nearest.end) / 2 : center;
  }

  function setZoom(index, anchorMs) {
    index = Math.max(0, Math.min(ZOOM_LEVELS.length - 1, index));
    const anchor = Number.isFinite(anchorMs) ? anchorMs : currentPlayTime();
    const ratio = viewDuration ? (anchor - viewStart) / viewDuration : 0.5;
    viewDuration = ZOOM_LEVELS[index];
    zoomIndex = index;
    viewStart = anchor - ratio * viewDuration;
    clampView();
    updateZoomLabel();
    render();
  }

  function tickStepFor(duration) {
    if (duration >= 12 * 3600000) return 2 * 3600000;
    if (duration >= 4 * 3600000) return 3600000;
    if (duration >= 90 * 60000) return 15 * 60000;
    if (duration >= 30 * 60000) return 5 * 60000;
    if (duration >= 10 * 60000) return 60000;
    return 30000;
  }

  function fmtTick(absMs, step) {
    const d = new Date(absMs + offset * 1000);
    const hh = pad(d.getUTCHours());
    const mm = pad(d.getUTCMinutes());
    const ss = pad(d.getUTCSeconds());
    return step < 60000 ? `${hh}:${mm}:${ss}` : `${hh}:${mm}`;
  }

  function render() {
    dayEl.querySelectorAll(".timeline-tick, .timeline-segment, .timeline-ruler-label")
      .forEach((el) => el.remove());

    const key = dateEl.value;
    if (!key) {
      setEmpty(true);
      summaryEl.textContent = "Choose a day.";
      return;
    }

    const dayStart = startOfLocalDay(key);
    if (viewDuration >= DAY_MS) {
      zoomIndex = 0;
      viewDuration = DAY_MS;
      viewStart = dayStart;
    }
    clampView();
    updateZoomLabel();

    const start = viewStart;
    const end = viewStart + viewDuration;
    const visible = segments.filter((s) => s.start < end && s.end > start);
    const step = tickStepFor(viewDuration);

    for (let t = Math.ceil(start / step) * step; t < end; t += step) {
      const left = ((t - start) / viewDuration) * 100;
      const tick = document.createElement("div");
      tick.className = "timeline-tick";
      tick.style.left = left + "%";
      dayEl.appendChild(tick);

      const label = document.createElement("span");
      label.className = "timeline-ruler-label";
      label.style.left = left + "%";
      label.textContent = fmtTick(t, step);
      dayEl.appendChild(label);
    }

    visible.forEach((s) => {
      const el = document.createElement("div");
      el.className = "timeline-segment";
      if (selected && selected.path === s.path) el.classList.add("active");
      if (s.live) el.classList.add("live");
      const left = ((Math.max(s.start, start) - start) / viewDuration) * 100;
      const width = ((Math.min(s.end, end) - Math.max(s.start, start)) / viewDuration) * 100;
      el.style.left = left + "%";
      el.style.width = Math.max(0.12, width) + "%";
      el.title = `${fmtTime(s.start)} · ${s.path}`;
      el.addEventListener("click", () => {
        if (Date.now() < suppressClickUntil) return;
        playSegment(s);
      });
      dayEl.appendChild(el);
    });

    setEmpty(visible.length === 0);
    updatePlayhead();
    const mb = visible.reduce((n, s) => n + Number(s.size || 0), 0) / 1048576;
    summaryEl.textContent = `${visible.length} visible · ${mb.toFixed(1)} MB`;
  }

  function setPlayhead(absMs) {
    if (!selected && !absMs) { playhead.style.display = "none"; return; }
    if (!dateEl.value) { playhead.style.display = "none"; return; }
    const pct = ((absMs - viewStart) / viewDuration) * 100;
    if (pct < 0 || pct > 100) { playhead.style.display = "none"; return; }
    playhead.style.display = "block";
    playhead.style.left = pct + "%";
  }

  function updatePlayhead() {
    if (!selected) { playhead.style.display = "none"; return; }
    setPlayhead(selected.start + (player.currentTime || 0) * 1000);
  }

  function segmentAt(absMs) {
    let previous = null;
    for (const s of segments) {
      if (absMs >= s.start && absMs < s.end) return s;
      if (s.start <= absMs) previous = s;
    }
    return previous || segments[0] || null;
  }

  function timeFromPointer(event) {
    const rect = dayEl.getBoundingClientRect();
    const ratio = Math.min(1, Math.max(0, (event.clientX - rect.left) / rect.width));
    return viewStart + ratio * viewDuration;
  }

  async function playSegment(s, offsetSec = 0, autoplay = true) {
    const token = ++loadToken;
    advanceState = "loading";
    selected = s;
    const label = `${fmtTime(s.start)} · ${fmtOffset(offset)}`;
    playerLabel.textContent = `Loading ${s.path.split("/").slice(-2).join("/")}…`;
    render();
    try {
      // Brave's Range handling on this CGI stalled playback; the validated
      // browser fix (2026-12-02 session) is one whole-file fetch + Blob URL.
      const blob = await loadBlob(s.path);
      if (token !== loadToken) return;
      if (objectUrl) URL.revokeObjectURL(objectUrl);
      objectUrl = URL.createObjectURL(blob);
      // Muted autoplay is allowed without user activation; start as soon as
      // the blob is attached instead of only after the metadata wait.
      player.muted = true;
      player.autoplay = true;
      player.src = objectUrl;
      if (autoplay) player.play().catch(() => {});
      playerLabel.textContent = label + " · " + (blob.size / 1048576).toFixed(1) + " MB";
      await new Promise((resolve) => {
        if (player.readyState >= 1) return resolve();
        const done = () => { player.removeEventListener("loadedmetadata", done); resolve(); };
        player.addEventListener("loadedmetadata", done);
        setTimeout(done, 3000);
      });
      if (token !== loadToken) return;
      const duration = Number.isFinite(player.duration) ? player.duration : offsetSec;
      const seek = Math.max(0, Math.min(offsetSec, duration || offsetSec));
      if (seek > 0) player.currentTime = seek;
      updatePlayhead();
      if (autoplay) {
        try {
          await player.play();
        } catch (_) {
          playerLabel.textContent = label + " · press play";
        }
      }
      prefetchNext();
    } catch (error) {
      if (token === loadToken) {
        playerLabel.textContent = "Unable to load " + s.path.split("/").pop() + ": " + error.message;
      }
    }
  }

  async function playNext() {
    if (!selected) return;
    const next = segmentNextOf(selected);
    if (!next) {
      playerLabel.textContent = "End of recordings";
      return;
    }
    const nextKey = localDateKey(next.start);
    if (dateEl.value !== nextKey) {
      dateEl.value = nextKey;
      fitDay();
      render();
    } else if (next.start < viewStart || next.start >= viewStart + viewDuration) {
      viewStart = next.start - viewDuration / 2;
      clampView();
      render();
    }
    await playSegment(next, 0, true);
  }

  dayEl.addEventListener("pointerdown", (event) => {
    if (!dateEl.value || !segments.length) return;
    if (event.shiftKey) {
      panning = true;
      panStartX = event.clientX;
      panStartView = viewStart;
      try { dayEl.setPointerCapture(event.pointerId); } catch (_) {}
      event.preventDefault();
      return;
    }
    scrubbing = true;
    scrubTarget = timeFromPointer(event);
    try { dayEl.setPointerCapture(event.pointerId); } catch (_) {}
    setPlayhead(scrubTarget);
    event.preventDefault();
  });

  dayEl.addEventListener("pointermove", (event) => {
    if (panning) {
      const rect = dayEl.getBoundingClientRect();
      const dx = event.clientX - panStartX;
      viewStart = panStartView - (dx / rect.width) * viewDuration;
      clampView();
      render();
      return;
    }
    if (!scrubbing) return;
    scrubTarget = timeFromPointer(event);
    setPlayhead(scrubTarget);
  });

  dayEl.addEventListener("pointerup", (event) => {
    if (panning) {
      panning = false;
      suppressClickUntil = Date.now() + 400;
      return;
    }
    if (!scrubbing) return;
    scrubbing = false;
    const target = timeFromPointer(event);
    const s = segmentAt(target);
    if (!s) return;
    suppressClickUntil = Date.now() + 400;
    const seek = Math.max(0, (target - s.start) / 1000);
    if (selected && selected.path === s.path && player.src && Number.isFinite(player.duration)) {
      player.currentTime = Math.min(seek, player.duration);
      player.play().catch(() => {});
      updatePlayhead();
      return;
    }
    playSegment(s, seek, true);
  });

  player.addEventListener("timeupdate", updatePlayhead);
  player.addEventListener("loadedmetadata", updatePlayhead);
  const blobCache = new Map();
  function cacheGet(key) {
    const blob = blobCache.get(key);
    if (blob) { blobCache.delete(key); blobCache.set(key, blob); }
    return blob;
  }
  function cachePut(key, blob) {
    blobCache.delete(key);
    blobCache.set(key, blob);
    while (blobCache.size > 3) {
      const oldest = blobCache.keys().next().value;
      blobCache.delete(oldest);
    }
  }
  async function loadBlob(path) {
    let blob = cacheGet(path);
    if (!blob) {
      const response = await fetch(VIDEO + path, { cache: "no-store" });
      if (!response.ok) throw new Error("HTTP " + response.status);
      blob = await response.blob();
      cachePut(path, blob);
    }
    return blob;
  }
  function segmentNextOf(s) {
    if (!segments.length) return null;
    const ordered = [...segments].sort((a, b) => a.start - b.start);
    let index = ordered.findIndex((x) => x.path === s.path);
    if (index < 0) index = ordered.findIndex((x) => x.start === s.start);
    return ordered[index + 1] || null;
  }
  function prefetchNext() {
    try {
      const next = segmentNextOf(selected);
      if (!next || blobCache.has(next.path)) return;
      fetch(VIDEO + next.path, { cache: "no-store" })
        .then((r) => (r.ok ? r.blob() : null))
        .then((b) => { if (b) cachePut(next.path, b); })
        .catch(() => {});
    } catch (_) {}
  }
  function requestAdvance() {
    if (advanceState !== "armed") return;
    advanceState = "firing";
    playNext().catch(() => {});
  }
  // Only arm once the new clip is actually playing, so the previous clip's
  // tail events cannot cascade multiple advances.
  player.addEventListener("playing", () => { if (selected) advanceState = "armed"; });
  player.addEventListener("ended", requestAdvance);
  player.addEventListener("timeupdate", () => {
    if (!selected || advanceState !== "armed") return;
    const d = player.duration;
    if (Number.isFinite(d) && d > 0 && d - player.currentTime <= 0.4) requestAdvance();
  });
  player.addEventListener("canplay", () => {
    if (player.autoplay && player.paused) player.play().catch(() => {});
  });

  async function setTimezone(value) {
    offset = Number(value);
    await fetch(`${API}?tz=${encodeURIComponent(String(offset))}`, { method: "POST" });
    tzEl.value = String(offset);
    const key = selected ? localDateKey(selected.start) : (dateEl.value || localDateKey(Date.now()));
    dateEl.value = key;
    fitDay();
    render();
  }

  async function load() {
    summaryEl.textContent = "Loading recordings…";
    try {
      const response = await fetch(API, { cache: "no-store" });
      if (response.status === 401) {
        summaryEl.textContent = "Sign in required";
        setEmpty(true);
        window.location.href = "/login.html?next=" + encodeURIComponent("/preview.html");
        return;
      }
      const data = await response.json();
      if (data.tz_set) offset = Number(data.offset || 0);
      segments = (data.segments || []).map(parseSegment).sort((a, b) => a.start - b.start);
      // Segments are contiguous on disk (rmr writes whole files back to back):
      // derive the real segment length from the spacing instead of assuming
      // one minute, otherwise a 5-minute segment shows a 4-minute hole.
      const gaps = [];
      for (let i = 1; i < segments.length; i++) {
        const d = segments[i].start - segments[i - 1].start;
        if (d > 30000 && d <= 30 * 60000) gaps.push(d);
      }
      gaps.sort((a, b) => a - b);
      const typical = gaps.length ? gaps[Math.floor(gaps.length / 2)] : 5 * 60000;
      const nowMs = Date.now();
      for (let i = 0; i < segments.length; i++) {
        const s = segments[i];
        const next = segments[i + 1];
        let end = next ? next.start : s.start + typical;
        if (end - s.start > Math.max(2 * typical, 15 * 60000)) end = s.start + typical;
        if (i === segments.length - 1 && nowMs - s.start < 30 * 60000) end = Math.max(end, nowMs);
        s.end = Math.max(s.start + 1000, end);
        s.live = i === segments.length - 1 && nowMs - s.start < 30 * 60000;
      }
      makeTzOptions();

      const latest = segments.reduce((a, b) => (!a || b.start > a.start ? b : a), null);
      if (!dateEl.value || !selected) {
        dateEl.value = latest ? localDateKey(latest.start) : localDateKey(Date.now());
        fitDay();
      } else {
        clampView();
      }
      updateZoomLabel();
      render();
      // On the live-preview page the playback window mirrors the earlier
      // camera-preview behaviour: show the latest completed segment at once.
      if ((document.body.id === "page-preview" || document.body.id === "page-recordings") && !selected && segments.length) {
        const pick = segments.length > 1 ? segments[segments.length - 2] : segments[0];
        player.muted = true;
        playSegment(pick, 0, true).catch(() => {});
      }
    } catch (error) {
      summaryEl.textContent = "Unable to load recordings.";
      emptyEl.textContent = error.message;
      setEmpty(true);
    }
  }

  // Fast initial playback: resolve the newest completed clip directly and
  // stream it, instead of waiting for the full timeline scan / whole-file blob.
  function segmentFromPath(path, size) {
    const parts = String(path || "").split("/");
    if (parts.length < 3) return null;
    const name = parts[parts.length - 1].replace(/\.mp4$/, "").replace(/\.[0-9]+$/, "");
    const day = parts[parts.length - 3];
    const [y, m, d] = String(day).split("-").map(Number);
    const [hh, mm, ss] = name.split("-").map(Number);
    if (![y, m, d, hh, mm, ss].every(Number.isFinite)) return null;
    const start = Date.UTC(y, m - 1, d, hh, mm, ss);
    return { path, size: Number(size) || 0, start, end: start + 60000 };
  }

  async function playLatestFast() {
    if (selected) return;
    try {
      const response = await fetch("/x/latest-recording.cgi", { cache: "no-store" });
      if (!response.ok) return;
      const data = await response.json();
      const seg = segmentFromPath(data.path, data.size);
      if (!seg || selected) return;
      player.muted = true;
      await playSegment(seg, 0, true);
    } catch (_) { /* fall back to the timeline load */ }
  }

  tzEl.addEventListener("change", (e) => setTimezone(e.target.value));
  dateEl.addEventListener("change", () => { fitDay(); render(); });
  refreshEl.addEventListener("click", load);
  zoomInEl.addEventListener("click", () => setZoom(zoomIndex + 1));
  zoomOutEl.addEventListener("click", () => setZoom(zoomIndex - 1));
  zoomFitEl.addEventListener("click", () => { fitDay(); render(); });
  dayEl.addEventListener("wheel", (event) => {
    if (!dateEl.value) return;
    event.preventDefault();
    const target = timeFromPointer(event);
    const near = segmentAt(target);
    const anchor = near ? Math.max(near.start, Math.min(target, near.end)) : currentPlayTime();
    setZoom(zoomIndex + (event.deltaY < 0 ? 1 : -1), anchor);
  }, { passive: false });

  setInterval(() => {
    const now = Date.now();
    const d = new Date(now + offset * 1000);
    clockEl.textContent = `now ${pad(d.getUTCHours())}:${pad(d.getUTCMinutes())} ${fmtOffset(offset)}`;
  }, 1000);

  makeTzOptions();
  load();
  if (document.body.id === "page-preview" || document.body.id === "page-recordings") playLatestFast();
})();
