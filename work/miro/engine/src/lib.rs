use ort::{
    session::Session,
    value::{DynValue, Tensor},
};
use sha2::{Digest, Sha256};
use std::{
    collections::HashMap,
    ffi::{c_char, CStr},
    path::Path,
    sync::Mutex,
    time::Instant,
};

type Result<T> = std::result::Result<T, Box<dyn std::error::Error>>;
const RUNTIME_SHA: &str = "443c0065fcdba17618ddef05050308f4b471893c5c7da0337d6957c9073ad8a7";
const VOCAB_SHA: &str = "d7fb2e70de9f0c2c65b822a8fbf604655bfef6d0dcd8f1975d73f1cd5ea7f038";
const SMALL: &str = "e036febfb8f7bdf941f1637be127ff539ea95b937a4c2a27f4c6ab897138fc6c";
const EARLY: &str = "ceeb3a8def8ed00277063146121fe1ce152eba34006c23844a1c0c0ed188bad4";
const LARGE: &str = "827d9ecae4fdfb8ac06d15fbcef827705a55f72ea5e39c96f805f2f1350ee58f";

pub fn verify(path: &Path, expected: &str) -> Result<()> {
    let digest = Sha256::digest(std::fs::read(path)?);
    if format!("{digest:x}") != expected {
        return Err("file digest mismatch".into());
    }
    Ok(())
}
struct Cache {
    states: [DynValue; 4],
    prior: Vec<i64>,
    paths: Vec<Vec<i64>>,
}
// Pause only short-word reviews. A single slow call can be a scheduling
// spike, while repeated timeouts need the original full backoff.
#[derive(Default)]
enum LastTimeout {
    #[default]
    None,
    PreviousField,
    CurrentField,
}

#[derive(Default)]
struct ShortPause {
    remaining: u8,
    timeout: LastTimeout,
}

impl ShortPause {
    fn clear_field(&mut self) {
        self.remaining = 0;
        if let LastTimeout::CurrentField = self.timeout {
            self.timeout = LastTimeout::PreviousField;
        }
    }

    fn skip(&mut self) -> bool {
        if self.remaining == 0 {
            return false;
        }
        self.remaining -= 1;
        true
    }

    fn finish(&mut self, scores: Result<Vec<f32>>, elapsed_us: u128) -> Option<Vec<f32>> {
        match scores {
            Ok(values) if elapsed_us <= 1500 => {
                self.timeout = LastTimeout::None;
                Some(values)
            }
            Ok(_) => {
                self.remaining = match self.timeout {
                    LastTimeout::None => 1,
                    LastTimeout::PreviousField => 2,
                    LastTimeout::CurrentField => 12,
                };
                self.timeout = LastTimeout::CurrentField;
                None
            }
            Err(_) => {
                self.remaining = 12;
                self.timeout = LastTimeout::None;
                None
            }
        }
    }
}

pub struct Model {
    session: Session,
    vocab: HashMap<char, i64>,
    layers: i64,
    heads: i64,
    cache: Option<Cache>,
    short_pause: ShortPause,
}
impl Model {
    pub fn load(runtime: &Path, dir: &Path, kind: &str) -> Result<Self> {
        let (stem, sha, layers, heads) = match kind {
            "v1" => ("rerank-6x256", EARLY, 6, 4),
            "v2" => ("rerank-6x256", SMALL, 6, 4),
            "large" => ("rerank-8x448", LARGE, 8, 8),
            _ => return Err("unknown model".into()),
        };
        let file = dir.join(format!("{stem}.ort"));
        let tokens = dir.join(format!("{stem}.vocab.json"));
        verify(&file, sha)?;
        verify(&tokens, VOCAB_SHA)?;
        verify(runtime, RUNTIME_SHA)?;
        let data: serde_json::Value = serde_json::from_slice(&std::fs::read(tokens)?)?;
        let vocab = data["tokens"]
            .as_array()
            .ok_or("missing tokens")?
            .iter()
            .enumerate()
            .filter_map(|(i, v)| {
                let mut chars = v.as_str()?.chars();
                let c = chars.next()?;
                chars.next().is_none().then_some((c, i as i64))
            })
            .collect();
        let env = ort::init_from(runtime)?
            .with_name("Miro")
            .with_telemetry(false)
            .build()?;
        let session = Session::builder(&env)?
            .with_intra_threads(1)
            .map_err(ort::Error::<()>::from)?
            .with_execution_providers([ort::ep::CPU::default().with_arena_allocator(false).build()])
            .map_err(ort::Error::<()>::from)?
            .commit_from_file(file)?;
        Ok(Self {
            session,
            vocab,
            layers,
            heads,
            cache: None,
            short_pause: ShortPause::default(),
        })
    }
    pub fn clear(&mut self) {
        self.cache = None;
        // The first request after focus is always eligible. Only the
        // previous timeout bit survives, never words or cached states.
        self.short_pause.clear_field();
    }
    fn empty(&self, prior: Vec<i64>) -> Result<Cache> {
        let tensor =
            |dims: Vec<i64>| Tensor::from_array((dims, Vec::<f32>::new())).map(|v| v.into_dyn());
        let dim = if self.heads == 8 { 56 } else { 64 };
        let shape = vec![self.layers, self.heads, 0, dim];
        Ok(Cache {
            states: [
                tensor(shape.clone())?,
                tensor(shape)?,
                tensor(vec![0, dim * self.heads])?,
                tensor(vec![0])?,
            ],
            prior,
            paths: vec![],
        })
    }
    pub fn score(&mut self, prior: &str, pool: &[&str]) -> Result<Vec<f32>> {
        if !(2..=12).contains(&pool.len())
            || pool.iter().any(|s| s.is_empty() || s.chars().count() > 32)
        {
            return Err("invalid candidate count or length".into());
        }
        let encode = |c: char| *self.vocab.get(&c).unwrap_or(&1);
        let prior: Vec<_> = std::iter::once(2)
            .chain(
                prior
                    .chars()
                    .rev()
                    .take(32)
                    .map(encode)
                    .collect::<Vec<_>>()
                    .into_iter()
                    .rev(),
            )
            .collect();
        let bodies: Vec<Vec<i64>> = pool
            .iter()
            .map(|s| s.chars().map(encode).collect())
            .collect();
        let width = bodies.iter().map(Vec::len).max().unwrap();
        // A prefix-only cache is exact for consecutive single characters.
        // Score the first word with its prefix to preserve cold-run scores.
        let (mut cache, old) = match self.cache.take() {
            Some(c)
                if c.prior == prior
                    && c.paths.len() < 96
                    && (width == 1 || !c.paths.is_empty()) =>
            {
                let old = c.prior.len() + c.paths.len();
                (c, old)
            }
            _ => (self.empty(prior)?, 0),
        };
        let root = cache.prior.len();
        let mut ids = vec![0; pool.len() * width];
        let mut parents = ids.clone();
        let mut lengths = Vec::with_capacity(pool.len());
        for (row, body) in bodies.iter().enumerate() {
            lengths.push(body.len() as i64);
            for (j, &id) in body.iter().enumerate() {
                ids[row * width + j] = id;
                let index = if j == 0 {
                    root - 1
                } else {
                    let prefix = &body[..j];
                    let pos = cache
                        .paths
                        .iter()
                        .position(|p| p == prefix)
                        .unwrap_or_else(|| {
                            cache.paths.push(prefix.to_vec());
                            cache.paths.len() - 1
                        });
                    root + pos
                };
                parents[row * width + j] = index as i64;
            }
        }
        // Context is a chain. Each subsequent token sees only its own ancestors.
        let total = root + cache.paths.len();
        let mut visible = Vec::with_capacity((total - old) * total);
        let mut positions = Vec::new();
        let mut nodes = Vec::new();
        for index in old..total {
            if index < root {
                nodes.push(cache.prior[index]);
                positions.push(index as i64);
                visible.extend((0..total).map(|i| i <= index));
            } else {
                let path = &cache.paths[index - root];
                nodes.push(*path.last().unwrap());
                positions.push((root + path.len() - 1) as i64);
                visible.extend(std::iter::repeat_n(true, root));
                visible.extend(
                    cache
                        .paths
                        .iter()
                        .map(|ancestor| path.starts_with(ancestor)),
                );
            }
        }
        let (n, b, w) = (nodes.len() as i64, pool.len() as i64, width as i64);
        let [k, v, h, z] = cache.states;
        let mut result = self.session.run(ort::inputs![
            "cache_k"=>k,"cache_v"=>v,"cache_h"=>h,"cache_z"=>z,
            "nodes"=>Tensor::from_array(([n],nodes))?,
            "positions"=>Tensor::from_array(([n],positions))?,
            "visible"=>Tensor::from_array(([n,total as i64],visible))?,
            "candidates"=>Tensor::from_array(([b,w],ids))?,
            "steps"=>Tensor::from_array(([b,w],parents))?,
            "lengths"=>Tensor::from_array(([b],lengths))?
        ])?;
        let mut scores = result["scores"].try_extract_tensor::<f32>()?.1.to_vec();
        for (s, body) in scores.iter_mut().zip(bodies.iter()) {
            *s -= 9.9 * body.iter().filter(|&&i| i == 1).count() as f32 / body.len() as f32;
        }
        if scores.len() != pool.len() || !scores.iter().all(|s| s.is_finite()) {
            return Err("invalid model output".into());
        }
        cache.states = [
            result.remove("next_k").ok_or("no k")?,
            result.remove("next_v").ok_or("no v")?,
            result.remove("next_h").ok_or("no h")?,
            result.remove("next_z").ok_or("no z")?,
        ];
        self.cache = Some(cache);
        Ok(scores)
    }
}

pub fn winner(scores: &[f32], width: usize) -> usize {
    let margin = if width == 1 { 3.0 } else { 1.5 };
    let mut best = 0;
    for i in 1..scores.len() {
        // Jumping two positions needs stronger evidence than a pairwise
        // swap, including a clear lead over the runner-up.
        if width == 1
            && i == 2
            && (scores[i] <= scores[0] + 4.5 || scores[i] <= scores[1] + 3.0)
        {
            continue;
        }
        if scores[i] > scores[0] + margin && scores[i] > scores[best] + 0.08 {
            best = i;
        }
    }
    best
}

// New contenders need a clear lead over the entire page. Otherwise
// retain the previous shortlist and its stricter third-place rule.
fn context_winner(prior: &str, scores: &[f32], width: usize) -> usize {
    if width != 1 {
        return winner(scores, width);
    }
    let long = prior.chars().count() >= 4;
    for i in 1..scores.len() {
        let lead = if scores[i] >= -5.0 && scores[i] > scores[0] + 2.5 {
            1.5
        } else if i >= 3 && scores[i] >= -6.0 {
            if long {
                2.5
            } else {
                3.0
            }
        } else {
            continue;
        };
        if scores
            .iter()
            .enumerate()
            .all(|(j, &score)| i == j || scores[i] > score + lead)
        {
            return i;
        }
    }
    let scores = &scores[..scores.len().min(3)];
    let current = winner(scores, width);
    if current != 0 || !long {
        return current;
    }
    for i in 1..scores.len() {
        if scores[i] >= -6.0
            && scores
                .iter()
                .enumerate()
                .all(|(j, &score)| i == j || scores[i] > score + 2.25)
        {
            return i;
        }
    }
    0
}

// The two whole readings are tagged by the filter. A protected dictionary
// term or a difference of just one character requires a larger lead.
fn sentence_pair(request: &str) -> Option<([&str; 2], f32)> {
    let protected = match request.as_bytes().first()? {
        b'!' => true,
        b'~' => false,
        _ => return None,
    };
    let (a, b) = request[1..].split_once('|')?;
    if a == b
        || !(5..=16).contains(&a.chars().count())
        || a.len() != b.len()
        || !a
            .chars()
            .chain(b.chars())
            .all(|c| ('\u{3400}'..='\u{9fff}').contains(&c))
    {
        return None;
    }
    let margin = if protected {
        1.5
    } else if a.chars().zip(b.chars()).filter(|(a, b)| a != b).count() == 1 {
        1.0
    } else {
        0.75
    };
    Some(([a, b], margin))
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn only_repeated_timeouts_trigger_the_full_pause() {
        let mut pause = ShortPause::default();
        for expected in [1, 12, 12] {
            assert!(pause.finish(Ok(vec![1.0]), 1501).is_none());
            for _ in 0..expected {
                assert!(pause.skip());
            }
            assert!(!pause.skip());
        }
        assert_eq!(pause.finish(Ok(vec![2.0]), 1500), Some(vec![2.0]));
        assert!(pause.finish(Ok(vec![0.0]), 1501).is_none());
        assert!(pause.skip());
        assert!(!pause.skip());
    }

    #[test]
    fn focus_clears_the_wait_but_remembers_only_a_timeout() {
        let mut pause = ShortPause::default();
        assert!(pause.finish(Ok(vec![]), 1501).is_none());
        pause.clear_field();
        pause.clear_field();
        assert!(!pause.skip());
        assert!(pause.finish(Ok(vec![]), 1501).is_none());
        assert!(pause.skip());
        assert!(pause.skip());
        assert!(!pause.skip());
        assert!(pause.finish(Ok(vec![]), 1501).is_none());
        assert_eq!(pause.remaining, 12);
        pause.clear_field();
        assert!(!pause.skip());
        assert!(pause.finish(Ok(vec![]), 1500).is_some());
        assert!(pause.finish(Ok(vec![]), 1501).is_none());
        assert_eq!(pause.remaining, 1);
    }

    #[test]
    fn inference_error_is_not_a_timeout() {
        let mut pause = ShortPause::default();
        assert!(pause.finish(Err("model error".into()), 100).is_none());
        assert!(matches!(pause.timeout, LastTimeout::None));
        for _ in 0..12 {
            assert!(pause.skip());
        }
        assert!(!pause.skip());
    }

    #[test]
    #[ignore = "requires IME_BIN pointing to an extracted test runtime"]
    fn reuse_single_context_without_changing_scores() -> Result<()> {
        let dir = std::path::PathBuf::from(std::env::var_os("IME_BIN").unwrap()).join("miro-lm");
        let mut model = Model::load(&dir.join("onnxruntime.dll"), &dir, "v2")?;
        let prior = "给您";
        let next = ["退", "推", "腿", "褪", "蜕"];
        let words = ["推荐", "退件"];
        let expected = model.score(prior, &next)?;
        model.clear();
        let expected_words = model.score(prior, &words)?;
        model.clear();
        model.score(prior, &["突", "图", "土"])?;
        assert!(model.cache.as_ref().is_some_and(|c| c.paths.is_empty()));
        assert_eq!(model.score(prior, &next)?, expected);
        assert_eq!(model.score(prior, &words)?, expected_words);
        assert!(model.short_pause.finish(Ok(vec![]), 1501).is_none());
        model.clear();
        assert!(model.cache.is_none());
        assert!(!model.short_pause.skip());
        assert!(matches!(model.short_pause.timeout, LastTimeout::PreviousField));
        assert!(model.short_pause.finish(Ok(vec![]), 100).is_some());
        model.clear();
        assert!(matches!(model.short_pause.timeout, LastTimeout::None));
        Ok(())
    }
    #[test]
    fn only_equal_complete_sentence_pairs_can_be_scored() {
        assert_eq!(
            sentence_pair("~我们要求出发|我们一起吃饭"),
            Some((["我们要求出发", "我们一起吃饭"], 0.75))
        );
        assert_eq!(
            sentence_pair("~用好自贸试验区|用户自贸试验区").unwrap().1,
            1.0
        );
        assert_eq!(sentence_pair("!北京全聚德|北京全局的").unwrap().1, 1.5);
        for words in [
            "",
            "~",
            "测试|形式",
            "~测试|形式",
            "~我们一起吃饭",
            "我们一起吃饭|我们一起出发",
            "~我们一起吃饭|我们一起吃饭",
            "~我们一起吃饭|我们一起吃",
            "~我们一起吃饭|我们一起吃abc",
            "~我们一起吃饭|我们一起出发|我们要求出发",
            "~超过十六个字的这个例子不应进入模型|超过十六个字的这个例子不应进来模型",
        ] {
            assert!(sentence_pair(words).is_none(), "{words}");
        }
    }
    #[test]
    fn close_scores_keep_the_current_choice() {
        assert_eq!(winner(&[-4.0, -2.75], 2), 0);
        assert_eq!(winner(&[-4.0, -2.5], 2), 0);
        assert_eq!(winner(&[-4.0, -2.1], 2), 1);
        assert_eq!(winner(&[-4.0, -1.1], 1), 0);
        assert_eq!(winner(&[-4.0, -0.9], 1), 1);
    }
    #[test]
    fn third_character_must_clearly_beat_both_alternatives() {
        assert_eq!(winner(&[-7.0, -6.0, -1.0], 1), 2);
        assert_eq!(winner(&[-7.0, -3.2, -2.0], 1), 1);
        assert_eq!(winner(&[-7.0, -4.1, -2.4], 1), 0);
        assert_eq!(winner(&[-7.0, -8.0, -2.5], 1), 0);
    }
    #[test]
    fn longer_context_can_resolve_a_single_character_but_not_a_tie() {
        let scores = [-8.24, -5.61, -12.50];
        assert_eq!(context_winner("可以游玩多", &scores, 1), 1);
        assert_eq!(context_winner("游玩多", &scores, 1), 0);
        assert_eq!(
            context_winner("音乐创作上获过", &[-7.72, -10.53, -4.18], 1),
            2
        );
        assert_eq!(context_winner("有什么推荐", &[-8.95, -6.45, -10.0], 1), 0);
        assert_eq!(context_winner("我想知道", &[-7.0, -5.0, -4.0], 1), 0);
        assert_eq!(context_winner("我想知道", &[-7.0, -4.75], 1), 0);
        assert_eq!(context_winner("我想知道", &[-7.0, -5.0], 2), 1);
    }
    #[test]
    fn a_tail_character_needs_a_clear_lead_over_the_page() {
        let ambiguous = [-8.0, -6.8, -7.5, -3.0, -3.2, -8.1, -6.0];
        assert_eq!(context_winner("现在出发", &ambiguous, 1), 0);
        let clear = [-8.0, -6.8, -7.5, -6.3, -7.2, -8.1, -3.0];
        assert_eq!(context_winner("现在出发", &clear, 1), 6);
    }
    #[test]
    fn a_likely_character_must_beat_the_lead_and_the_nearest_rival() {
        let scores = [-6.9, -4.8, -3.0, -7.0, -9.1];
        assert_eq!(context_winner("确保相关", &scores, 1), 2);
        assert_eq!(context_winner("确保相关", &[-6.9, -4.5, -3.0, -7.0], 1), 0);
        assert_eq!(context_winner("确保相关", &[-6.9, -4.8, -3.0, -3.1], 1), 0);
        assert_eq!(context_winner("附近", &[-7.8, -8.0, -6.5, -4.9], 1), 3);
        assert_eq!(context_winner("附近", &[-7.4, -8.0, -6.5, -4.9], 1), 0);
        assert_eq!(context_winner("附近", &[-8.2, -8.0, -6.9, -5.1], 1), 0);
    }
    #[test]
    fn prior_stops_at_clause_and_needs_two_han_characters() {
        assert_eq!(local_prior("配置，收到邮件"), Some("收到邮件"));
        assert_eq!(local_prior("上一段。你"), None);
        assert_eq!(local_prior("10.0.0.1"), None);
        assert_eq!(local_prior("电脑里的API"), None);
        assert_eq!(local_prior("输入法的上下文只需最近十二个字").unwrap().chars().count(), 12);
    }
}
fn local_prior(text: &str) -> Option<&str> {
    let mut suffix = None;
    for (n, (pos, ch)) in text.char_indices().rev().take(12).enumerate() {
        if !('\u{3400}'..='\u{9fff}').contains(&ch) {
            break;
        }
        if n > 0 {
            suffix = Some(&text[pos..]);
        }
    }
    suffix
}
static SHARED: Mutex<Option<Model>> = Mutex::new(None);
#[no_mangle]
pub extern "C" fn miro_load() -> bool {
    std::panic::catch_unwind(|| {
        let Some(exe) = std::env::current_exe().ok() else {
            return false;
        };
        let Some(parent) = exe.parent() else {
            return false;
        };
        let dir = parent.join("miro-lm");
        let Ok(mut slot) = SHARED.lock() else {
            return false;
        };
        *slot = Model::load(&dir.join("onnxruntime.dll"), &dir, "v2").ok().and_then(|mut model| {
            model.score("测试", &["输入", "书写"]).ok()?;
            model.clear();
            Some(model)
        });
        slot.is_some()
    })
    .unwrap_or(false)
}
#[no_mangle]
pub extern "C" fn miro_clear() {
    if let Ok(mut slot) = SHARED.lock() {
        if let Some(m) = slot.as_mut() {
            m.clear()
        }
    }
}
#[no_mangle]
pub extern "C" fn miro_unload() {
    if let Ok(mut slot) = SHARED.lock() {
        *slot = None;
    }
}

fn pick_sentence(words: &str, start: Instant) -> usize {
    let Some((pair, margin)) = sentence_pair(words) else {
        return 0;
    };
    let Ok(mut slot) = SHARED.try_lock() else {
        return 0;
    };
    let Some(m) = slot.as_mut() else { return 0 };
    if !pair
        .iter()
        .all(|s| s.chars().all(|c| m.vocab.contains_key(&c)))
    {
        return 0;
    }
    // Do not retain either sentence or replace the short-word cache.
    let previous = m.cache.take();
    let scores = m.score("", &pair);
    m.cache = previous;
    match scores {
        Ok(v) if start.elapsed() <= std::time::Duration::from_micros(2500) => {
            usize::from(v[1] - v[0] > margin)
        }
        _ => 0,
    }
}

/// # Safety
/// Both pointers must refer to valid NUL-terminated buffers for this call.
#[no_mangle]
pub unsafe extern "C" fn miro_pick(prior: *const c_char, words: *const c_char) -> usize {
    if prior.is_null() || words.is_null() {
        return 0;
    }
    std::panic::catch_unwind(|| {
        let start = Instant::now();
        let (Ok(prior), Ok(words)) = (
            CStr::from_ptr(prior).to_str(),
            CStr::from_ptr(words).to_str(),
        ) else {
            return 0;
        };
        if prior.is_empty() {
            return pick_sentence(words, start);
        }
        let Some(prior) = local_prior(prior) else { return 0 };
        let Ok(mut slot) = SHARED.try_lock() else {
            return 0;
        };
        let Some(m) = slot.as_mut() else { return 0 };
        if m.short_pause.skip() {
            return 0;
        }
        let pool = words.split('|').take(12).collect::<Vec<_>>();
        let singles = pool.iter().all(|word| word.chars().count() == 1);
        if pool.len() > (if singles { 9 } else { 4 })
            || pool.iter().map(|s| s.chars().count()).sum::<usize>() > 32
        {
            return 0;
        }
        // An unknown character's token penalty is not contextual evidence
        // against a learned name. Keep a known pair if only the third is unknown.
        let known = pool
            .iter()
            .take_while(|word| word.chars().all(|ch| m.vocab.contains_key(&ch)))
            .count();
        if known < 2 {
            return 0;
        }
        let count = if singles { pool.len() } else { known };
        let result = m.score(prior, &pool[..count]);
        let Some(mut scores) = m.short_pause.finish(result, start.elapsed().as_micros()) else {
            return 0;
        };
        if singles && known < count {
            for i in known..count {
                if !m.vocab.contains_key(&pool[i].chars().next().unwrap()) {
                    scores[i] = f32::NEG_INFINITY;
                }
            }
        }
        context_winner(prior, &scores, pool[0].chars().count())
    })
    .unwrap_or(0)
}
