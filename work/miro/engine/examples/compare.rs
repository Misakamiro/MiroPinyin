use chinese_ime_lm::SentenceModel;
use miro_lm::{verify, winner, Model};
use serde_json::Value;
use std::{fs, path::PathBuf, time::Instant};

fn main() -> Result<(), Box<dyn std::error::Error>> {
    let args = std::env::args().skip(1).collect::<Vec<_>>();
    let base = PathBuf::from(&args[0]);
    let runtime = PathBuf::from(&args[1]).canonicalize()?;
    let kind = args[2].as_str();
    let cases: Vec<Value> = serde_json::from_slice(&fs::read(base.join("holdout.json"))?)?;
    let pools: Vec<Value> = serde_json::from_slice(&fs::read(&args[3])?)?;
    let load = Instant::now();
    let sentence = if kind == "sentence" {
        let file = base.join("s/sentence-model.safetensors");
        verify(
            &file,
            "86ac529510cb3b4968a5e6ade83ec8080f5b34a0a681e75c362accbbd387d1c1",
        )?;
        Some(SentenceModel::load(&fs::read(file)?)?)
    } else {
        None
    };
    let mut onnx = if sentence.is_none() {
        Some(Model::load(
            &runtime,
            &base.join(if kind == "v1" { "v1" } else { "v2" }),
            kind,
        )?)
    } else {
        None
    };
    let cold = load.elapsed().as_millis();
    let (mut won, mut lost, mut before) = (0, 0, 0);
    let mut times = vec![];
    assert_eq!(cases.len(), pools.len());
    for (row, output) in cases.iter().zip(&pools) {
        assert_eq!(row[0], output[0]);
        let prior = row[4].as_str().unwrap();
        let first = output[4][0].as_str().unwrap_or("");
        let size = first.chars().count();
        if !(2..=32).contains(&size) {
            continue;
        }
        let texts = output[4]
            .as_array()
            .unwrap()
            .iter()
            .filter_map(Value::as_str)
            .filter(|s| s.chars().count() == size)
            .collect::<Vec<_>>();
        if texts.len() < 2 {
            continue;
        }
        let start = Instant::now();
        let scores = if let Some(m) = &sentence {
            m.score(prior, &texts)
        } else {
            onnx.as_mut().unwrap().score(prior, &texts)?
        };
        times.push(start.elapsed().as_micros());
        let new = texts[winner(&scores, size)];
        before += usize::from(first == row[3]);
        won += usize::from(first != row[3] && new == row[3]);
        lost += usize::from(first == row[3] && new != row[3]);
    }
    times.sort();
    assert!(!times.is_empty());
    println!("{kind}: load_ms={cold} pools={} before={before} gained={won} lost={lost} p95_us={} p99_us={}",
             times.len(),times[times.len()*95/100],times[times.len()*99/100]);
    Ok(())
}
