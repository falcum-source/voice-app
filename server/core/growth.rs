//! Chart intervals and samples are both ordered by time. Consume each
//! sample once, preserving the database's open-left, closed-right bounds.
use std::cell::RefCell;

thread_local! {
    static DATA: RefCell<Vec<f64>> = const { RefCell::new(Vec::new()) };
}

#[no_mangle]
pub extern "C" fn growth_buffer(len: usize) -> *mut f64 {
    DATA.with_borrow_mut(|data| {
        data.resize(len, 0.0);
        data.as_mut_ptr()
    })
}

fn tenth(n: f64) -> f64 {
    (n * 10.0).round() / 10.0
}

struct Totals {
    minutes: f64,
    online: f64,
    online_peak: f64,
    voice_minutes: f64,
    voice: f64,
    voice_peak: f64,
    rooms_peak: f64,
}

impl Totals {
    fn new() -> Self {
        Self {
            minutes: 0.,
            online: 0.,
            online_peak: f64::NAN,
            voice_minutes: 0.,
            voice: 0.,
            voice_peak: f64::NAN,
            rooms_peak: f64::NAN,
        }
    }

    fn add(&mut self, row: &[f64]) {
        self.minutes += row[1];
        self.online += row[1] * row[2];
        self.online_peak = self.online_peak.max(row[3]);
        // A failed voice count is missing data, distinct from an empty call.
        if !row[4].is_nan() {
            self.voice_minutes += row[1];
            self.voice += row[1] * row[4];
            self.voice_peak = self.voice_peak.max(row[5]);
            self.rooms_peak = self.rooms_peak.max(row[6]);
        }
    }

    fn write(self, out: &mut [f64]) {
        out.fill(f64::NAN);
        out[1] = self.online_peak;
        out[3] = self.voice_peak;
        out[4] = self.rooms_peak;
        if self.minutes > 0. {
            out[0] = tenth(self.online / self.minutes);
        }
        if self.voice_minutes > 0. {
            out[2] = tenth(self.voice / self.voice_minutes);
            out[5] = tenth(self.voice / 60.);
        }
    }
}

#[no_mangle]
pub extern "C" fn growth_samples(buckets: usize, with_summary: bool) {
    DATA.with_borrow_mut(|data| {
        let (output, samples) = data.split_at_mut(buckets * 6);
        let (summary_out, samples) = samples.split_at_mut(if with_summary { 6 } else { 0 });
        let mut rows = samples.chunks_exact(7).peekable();
        let mut summary = Totals::new();
        for bucket in output.chunks_exact_mut(6) {
            let (start, end) = (bucket[0], bucket[1]);
            let mut totals = Totals::new();
            while let Some(row) = rows.next_if(|row| row[0] <= end) {
                if row[0] <= start {
                    continue;
                }
                totals.add(row);
                // Accumulate raw samples, never averages of rounded chart points.
                if with_summary {
                    summary.add(row);
                }
            }
            totals.write(bucket);
        }
        if with_summary {
            summary.write(summary_out);
        }
    })
}
