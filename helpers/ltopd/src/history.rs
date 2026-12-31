// The history: the figures the graphs draw, one row a whole beat for the last 30 minutes, kept whether anybody looks or not, so ltop
// opens with its graphs already drawn.
//
// A ROW A BEAT, A SLOT A SERIES. A collector asks for its series' slots when it lays itself out (`slot`) and writes its figures into the
// row (`set`): a beat touches one row, a few cache lines, whatever the history's length. NaN is "no figure". A series that is no more is
// let go of (`release`); its slot is another's once none of its figures are left.
use crate::util::{push_int, push_num, push_str};

/// The series a graph draws, where not every one there could be is recorded: those a machine would be asked for in vain (`cpu.user`,
/// `cpu.freq`, `cpu.watts`, `gpu.watts`, `gpu.clock` ...: the graph words of config/ltop.jsonc). Default: all of them.
#[derive(Default, Clone, PartialEq, Debug)]
pub struct Drawn(pub Option<Vec<String>>);

impl Drawn {
    pub fn has(&self, name: &str) -> bool {
        self.0.as_ref().is_none_or(|l| l.iter().any(|x| x == name))
    }
}

pub struct History {
    cap: usize,
    /// The slots a row has room for.
    width: usize,
    /// `cap` rows of `width` figures: row `n % cap` is the one being written.
    rows: Vec<f32>,
    /// Rows written since the start.
    n: u64,
    series: Vec<Series>,
}

struct Series {
    name: String,
    held: bool,
}

impl History {
    pub fn new(cap: usize) -> Self {
        let (cap, width) = (cap.max(1), 64);
        History { cap, width, rows: vec![f32::NAN; cap * width], n: 0, series: Vec::new() }
    }

    /// The ring's size in beats.
    pub fn cap(&self) -> usize {
        self.cap
    }

    /// Rows written since the start: what a client that has them all has.
    pub fn n(&self) -> u64 {
        self.n
    }

    /// How many of them the ring still holds.
    pub fn len(&self) -> u64 {
        self.missing(0).end - self.missing(0).start
    }

    pub fn is_empty(&self) -> bool {
        self.n == 0
    }

    /// The slot of a series: the one it had, else a free one.
    pub fn slot(&mut self, name: &str) -> usize {
        let i = match self.series.iter().position(|s| s.name == name) {
            Some(i) => i,
            None => match (0..self.series.len()).find(|&i| !self.series[i].held && !self.any(i)) {
                Some(i) => {
                    self.series[i].name = name.into();
                    i
                }
                None => {
                    if self.series.len() == self.width {
                        self.widen();
                    }
                    self.series.push(Series { name: name.into(), held: false });
                    self.series.len() - 1
                }
            },
        };
        self.series[i].held = true;
        i
    }

    /// The series of a slot is no more.
    pub fn release(&mut self, slot: usize) {
        self.series[slot].held = false;
    }

    /// This beat's figure of a slot.
    pub fn set(&mut self, slot: usize, v: f32) {
        let at = self.row(self.n) + slot;
        self.rows[at] = v;
    }

    /// The row is written: the next one starts empty.
    pub fn push(&mut self) {
        self.n += 1;
        self.clear();
    }

    /// Nothing written so far belongs in the row (it was read between two beats).
    pub fn clear(&mut self) {
        let at = self.row(self.n);
        self.rows[at..at + self.width].fill(f32::NAN);
    }

    fn row(&self, n: u64) -> usize {
        (n % self.cap as u64) as usize * self.width
    }

    /// The rows a reader that has `have` of them misses, as far as the ring still holds them. (The row being written takes a place.)
    fn missing(&self, have: u64) -> std::ops::Range<u64> {
        have.max((self.n + 1).saturating_sub(self.cap as u64)).min(self.n)..self.n
    }

    fn any(&self, slot: usize) -> bool {
        self.rows.iter().skip(slot).step_by(self.width).any(|v| !v.is_nan())
    }

    fn widen(&mut self) {
        let wide = self.width * 2;
        let mut rows = vec![f32::NAN; self.cap * wide];
        for (old, new) in self.rows.chunks_exact(self.width).zip(rows.chunks_exact_mut(wide)) {
            new[..self.width].copy_from_slice(old);
        }
        (self.rows, self.width) = (rows, wide);
    }

    /// The rows after the first `have`, by series, oldest first, as JSON members: `"n":120,"series":{"cpu.total":[1.2,...],"mem.swap":0}`.
    /// One number stands for a series that never changed, null for no figure; a series with none in these rows is left out.
    pub fn past(&self, have: u64, out: &mut Vec<u8>) {
        let rows = self.missing(have);
        out.extend_from_slice(b"\"n\":");
        push_int(out, (rows.end - rows.start) as i64);
        out.extend_from_slice(b",\"series\":");
        self.columns(rows, out);
    }

    /// The last row, as JSON: `{"cpu.total":1.2,...}`.
    pub fn last(&self, out: &mut Vec<u8>) {
        self.columns(self.missing(self.n.saturating_sub(1)), out);
    }

    fn columns(&self, rows: std::ops::Range<u64>, out: &mut Vec<u8>) {
        out.push(b'{');
        let mut first = true;
        for (slot, s) in self.series.iter().enumerate() {
            let col = || rows.clone().map(|n| self.rows[self.row(n) + slot]);
            let Some(one) = col().next() else { break };
            let still = col().all(|v| v.to_bits() == one.to_bits());
            if still && one.is_nan() {
                continue;
            }
            if !std::mem::take(&mut first) {
                out.push(b',');
            }
            push_str(out, &s.name);
            out.push(b':');
            if still {
                push_num(out, one as f64, 1);
                continue;
            }
            let mut sep = b'[';
            for v in col() {
                out.push(sep);
                push_num(out, v as f64, 1);
                sep = b',';
            }
            out.push(b']');
        }
        out.push(b'}');
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::{json, Value};

    fn past(h: &History, have: u64) -> Value {
        let mut o = vec![b'{'];
        h.past(have, &mut o);
        o.push(b'}');
        serde_json::from_slice(&o).unwrap()
    }

    #[test]
    fn rows_come_out_as_series_oldest_first() {
        let mut h = History::new(4);
        let a = h.slot("a");
        for i in 0..5 {
            h.set(a, i as f32 + 0.25);
            if i >= 3 {
                let b = h.slot("b");
                h.set(b, 10.0);
            }
            h.push();
        }
        // three rows are left (the fourth place is the row being written); b came late
        assert_eq!(past(&h, 0), json!({ "n": 3, "series": { "a": [2.3, 3.3, 4.3], "b": [null, 10, 10] } }));
        // what a reader that has four misses: one row, every series one number
        assert_eq!(past(&h, 4), json!({ "n": 1, "series": { "a": 4.3, "b": 10 } }));
        assert_eq!(past(&h, 5), json!({ "n": 0, "series": {} }));
        // a reader from before a restart cannot have more than there is
        assert_eq!(past(&h, 99), json!({ "n": 0, "series": {} }));
    }

    #[test]
    fn a_slot_let_go_is_taken_again_once_it_is_empty() {
        let mut h = History::new(3);
        let (a, b) = (h.slot("a"), h.slot("b"));
        h.set(a, 1.0);
        h.set(b, 2.0);
        h.push();
        h.release(a);
        assert_eq!(h.slot("c"), 2, "a still has a figure in the ring");
        assert_eq!(h.slot("a"), a, "it came back: its own slot");
        h.release(a);
        for _ in 0..3 {
            h.set(b, 2.0);
            h.push();
        }
        assert_eq!(h.slot("d"), a);
        assert_eq!(past(&h, 0)["series"], json!({ "b": 2 }), "nothing of a's under d's name");
    }

    #[test]
    fn a_row_grows_with_its_series() {
        let mut h = History::new(3);
        let s: Vec<usize> = (0..200).map(|i| h.slot(&format!("s{i}"))).collect();
        for i in &s {
            h.set(*i, *i as f32);
        }
        h.push();
        assert_eq!(past(&h, 0)["series"]["s199"], 199);
        assert_eq!(past(&h, 0)["series"].as_object().unwrap().len(), 200);
    }
}
