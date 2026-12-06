// Test program for tools/qemu-486-check.sh: threads, locks, channels, a caught panic, floats
// (some go through libm) and 128-bit integers. Compiled and run as an i486 under QEMU.
use std::collections::HashMap;
use std::sync::atomic::{AtomicU32, AtomicUsize, Ordering};
use std::sync::{mpsc, Arc, Mutex, OnceLock, RwLock};

static HITS: AtomicU32 = AtomicU32::new(0);
static NAME: OnceLock<String> = OnceLock::new();

fn main() {
    println!("main thread: {:?}", std::thread::current().id());
    NAME.get_or_init(|| "i486".to_string());
    let total = Arc::new(Mutex::new(0u64));
    let seen = Arc::new(RwLock::new(HashMap::new()));
    let done = Arc::new(AtomicUsize::new(0));
    let (tx, rx) = mpsc::channel();
    let mut handles = Vec::new();
    for n in 0..4u64 {
        let (total, seen, done, tx) = (total.clone(), seen.clone(), done.clone(), tx.clone());
        handles.push(std::thread::spawn(move || {
            for i in 0..10_000u64 {
                HITS.fetch_add(1, Ordering::Relaxed);
                *total.lock().unwrap() += i * n;
            }
            seen.write().unwrap().insert(n, format!("{:?}", std::thread::current().id()));
            done.fetch_add(1, Ordering::SeqCst);
            tx.send(n).unwrap();
        }));
    }
    drop(tx);
    for h in handles {
        h.join().unwrap();
    }
    let sum: u64 = rx.iter().sum();
    std::panic::set_hook(Box::new(|_| {}));
    let caught = std::panic::catch_unwind(|| {
        let v: Vec<u8> = Vec::new();
        v[std::hint::black_box(3)]
    })
    .is_err();
    let a = std::hint::black_box(2.75f64);
    println!(
        "hits={} total={} sum={} threads={} panic_caught={} name={}",
        HITS.load(Ordering::Relaxed),
        *total.lock().unwrap(),
        sum,
        done.load(Ordering::SeqCst),
        caught,
        NAME.get().unwrap()
    );
    println!(
        "floats: max={} floor={} round={} powf={:.6} sqrt={:.6} sin={:.6} parse={}",
        a.max(-1.25),
        a.floor(),
        a.round(),
        a.powf(-1.25),
        a.sqrt(),
        a.sin(),
        "6.0221e23".parse::<f64>().unwrap()
    );
    println!("i128: {}", (u64::MAX as u128) * 3 / 7);
    let ok = HITS.load(Ordering::Relaxed) == 40_000 && sum == 6 && caught && a.max(-1.25) == 2.75;
    println!("{}", if ok { "smoke test: ok" } else { "smoke test: WRONG RESULTS" });
    std::process::exit(if ok { 0 } else { 1 });
}
