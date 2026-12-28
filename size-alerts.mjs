// Tells the owners (ADMIN_EMAILS) when the server is filling up, so they know when it's time to move storage off it
// (the plan, Dec 2026: Cloudflare R2 for videos and files, uploaded straight to it, and Cloudflare in front of the
// site; see vps/README.md). Checked every hour from the machine's own numbers (machine.mjs): the disk at 70%, 80% and
// 90% full, and this month's traffic at 70% and 90% of the host's allowance, or on pace to run out. Each step is told
// once (a push to the owners' iPhones and an email), kept in the database so a restart doesn't tell it again; the
// disk's steps are told again only after it has gone back under them, the traffic's once a month.
//
// Only the live site checks (both sites run on the same machine, so the test site would say the same thing twice);
// SIZE_ALERTS=1 turns it on anywhere, SIZE_ALERTS=0 off.

const DISK_STEPS = [0.7, 0.8, 0.9];
const TRAFFIC_STEPS = [0.7, 0.9];
const TB = 1e12;
const GB = 1e9;

/// What to tell for [snapshot] (machine.mjs) given what was told before ([told]: { disk, traffic: { month, step } }):
/// { alerts: [{ title, body }], told } with the new [told] to keep.
export function sizeAlerts(snapshot, told = {}) {
  const alerts = [];
  const next = { disk: told.disk ?? 0, traffic: { ...(told.traffic ?? {}) } };
  const disk = snapshot?.disk;
  if (disk?.total > 0) {
    const share = disk.used / disk.total;
    const step = DISK_STEPS.filter(s => share >= s).length;
    if (step > next.disk) {
      const free = Math.max(disk.total - disk.used, 0);
      alerts.push({
        title: `Server disk ${Math.round(share * 100)}% full`,
        body: `${(free / GB).toFixed(0)} GB of ${(disk.total / GB).toFixed(0)} GB left. Time to move videos and files to Cloudflare R2 (ask Claude: "set up R2").`,
      });
    }
    // Back under a step (e.g. old videos made smaller): it can be told again later.
    next.disk = step;
  }
  const traffic = snapshot?.traffic;
  if (traffic?.limit > 0 && traffic.month) {
    if (next.traffic.month !== traffic.month) next.traffic = { month: traffic.month, step: 0, pace: false };
    const share = traffic.out / traffic.limit;
    const step = TRAFFIC_STEPS.filter(s => share >= s).length;
    const limitTB = (traffic.limit / TB).toFixed(0);
    if (step > next.traffic.step) {
      alerts.push({
        title: `${Math.round(share * 100)}% of this month's traffic used`,
        body: `${(traffic.out / TB).toFixed(1)} TB of ${limitTB} TB. Cloudflare R2 and Cloudflare in front of the site would take most of it off the server (ask Claude).`,
      });
      next.traffic.step = step;
    } else if (!step && !next.traffic.pace && traffic.expected > traffic.limit) {
      alerts.push({
        title: 'Traffic on pace to run out this month',
        body: `About ${(traffic.expected / TB).toFixed(1)} TB of ${limitTB} TB by the month's end at this pace. Cloudflare R2 and Cloudflare in front of the site would take most of it off the server (ask Claude).`,
      });
      next.traffic.pace = true;
    }
  }
  return { alerts, told: next };
}

/// Checks every [everyMs] and sends what sizeAlerts finds: [push](userIds, alert) and [email](alert).
export function createSizeAlerts({ db, machine, ownerIds, push, email, everyMs = 3600e3, log = console }) {
  db.exec('CREATE TABLE IF NOT EXISTS server_keys (name TEXT PRIMARY KEY, value TEXT NOT NULL)');
  const read = () => {
    try { return JSON.parse(db.prepare("SELECT value FROM server_keys WHERE name = 'size_alerts'").get()?.value ?? '{}'); } catch { return {}; }
  };
  const save = told => db.prepare("INSERT OR REPLACE INTO server_keys (name, value) VALUES ('size_alerts', ?)").run(JSON.stringify(told));

  function check() {
    let snapshot;
    try { snapshot = machine.snapshot(); } catch { return []; }
    const { alerts, told } = sizeAlerts(snapshot, read());
    save(told);
    for (const alert of alerts) {
      log.log?.(`Size alert: ${alert.title}. ${alert.body}`);
      try { push(ownerIds(), alert); } catch (error) { log.error?.('Size alert push failed:', error.message); }
      try { email(alert); } catch (error) { log.error?.('Size alert email failed:', error.message); }
    }
    return alerts;
  }

  const timer = setInterval(check, everyMs);
  timer.unref?.();
  // A first look a minute after starting (the machine's numbers need a moment).
  setTimeout(check, Math.min(60e3, everyMs)).unref?.();
  return { check, stop: () => clearInterval(timer) };
}
