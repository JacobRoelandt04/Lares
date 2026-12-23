// The totals' history: every graph's series for the last 30 minutes at the beat, kept whether anybody listens
// or not, so ltop opens with its graphs already drawn. One ring per series, f32, NaN for "no figure".
// A series that appears late is padded at its start; one that has not had a figure for a whole ring is dropped.
use serde_json::{json, Map, Value};
use std::collections::BTreeMap;

pub struct History {
    cap: usize,
    len: usize,  // samples pushed so far, capped at cap
    head: usize, // where the next sample goes
    series: BTreeMap<String, (Vec<f32>, usize)>, // name -> (ring, beats since its last figure)
}

impl History {
    pub fn new(cap: usize) -> Self {
        History { cap: cap.max(1), len: 0, head: 0, series: BTreeMap::new() }
    }

    /// One beat's figures (name -> value; a name missing this beat is NaN).
    pub fn push(&mut self, sample: &BTreeMap<String, f64>) {
        let cap = self.cap;
        for name in sample.keys() {
            if !self.series.contains_key(name) {
                self.series.insert(name.clone(), (vec![f32::NAN; cap], 0));
            }
        }
        for (name, (ring, idle)) in self.series.iter_mut() {
            match sample.get(name) {
                Some(v) if v.is_finite() => {
                    ring[self.head] = *v as f32;
                    *idle = 0;
                }
                _ => {
                    ring[self.head] = f32::NAN;
                    *idle += 1;
                }
            }
        }
        self.series.retain(|_, (_, idle)| *idle < cap);
        self.head = (self.head + 1) % cap;
        self.len = (self.len + 1).min(cap);
    }

    /// Every series, oldest first; NaN is null on the wire.
    pub fn dump(&self) -> Value {
        let mut m = Map::new();
        for (name, (ring, _)) in &self.series {
            let start = (self.head + self.cap - self.len) % self.cap;
            let v: Vec<Value> = (0..self.len)
                .map(|i| {
                    let x = ring[(start + i) % self.cap];
                    if x.is_nan() {
                        Value::Null
                    } else {
                        json!((x as f64 * 10.0).round() / 10.0)
                    }
                })
                .collect();
            m.insert(name.clone(), Value::Array(v));
        }
        json!({ "len": self.len, "series": m })
    }

    /// The ring's size in beats (what a client sizes its own rings by; `len` is only how far it has filled).
    pub fn cap(&self) -> usize {
        self.cap
    }

    pub fn names(&self) -> usize {
        self.series.len()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn ring_order_and_late_series() {
        let mut h = History::new(3);
        for i in 0..5 {
            let mut s = BTreeMap::new();
            s.insert("a".to_string(), i as f64);
            if i >= 3 {
                s.insert("b".to_string(), 10.0 + i as f64);
            }
            h.push(&s);
        }
        let d = h.dump();
        assert_eq!(d["series"]["a"], json!([2.0, 3.0, 4.0]));
        assert_eq!(d["series"]["b"], json!([null, 13.0, 14.0]));
    }
}
