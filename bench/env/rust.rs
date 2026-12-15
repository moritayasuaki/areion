// Direct calls to the C ABI, built with rustc --edition=2021 -O.
use std::env;
use std::fmt::Write;
use std::process;
use std::time::Instant;

extern "C" {
    fn areion256(out: *mut u8, input: *const u8);
    fn areion256_inverse(out: *mut u8, input: *const u8);
    fn areion512(out: *mut u8, input: *const u8);
    fn areion512_inverse(out: *mut u8, input: *const u8);
    fn areion256_many(out: *mut u8, input: *const u8, count: usize);
    fn areion256_inverse_many(out: *mut u8, input: *const u8, count: usize);
    fn areion512_many(out: *mut u8, input: *const u8, count: usize);
    fn areion512_inverse_many(out: *mut u8, input: *const u8, count: usize);
}

fn usage() -> ! {
    eprintln!("Expected 256|512|256-inverse|512-inverse BATCH(1..4096) ROUNDS(1..10000000)");
    process::exit(2)
}

fn count(s: &str, max: usize) -> usize {
    match s.parse::<usize>() {
        Ok(n) if (1..=max).contains(&n) && s.bytes().all(|b| b.is_ascii_digit()) => n,
        _ => usage(),
    }
}

fn main() {
    let args: Vec<_> = env::args().collect();
    if args.len() != 4 {
        usage();
    }
    let op = args[1].as_str();
    let width = match op {
        "256" | "256-inverse" => 32,
        "512" | "512-inverse" => 64,
        _ => usage(),
    };
    let batch = count(&args[2], 4096);
    let rounds = count(&args[3], 10_000_000);
    let len = width * batch;
    let mut storage = vec![0u8; len + 63];
    let offset = storage.as_ptr().align_offset(64);
    let buf = &mut storage[offset..offset + len];
    for (j, b) in buf.iter_mut().enumerate() {
        *b = (j * 29 + 7 + j / 256) as u8;
    }

    // Resolve the operation and count before starting each specialized loop.
    let p = buf.as_mut_ptr();
    macro_rules! measure {
        ($op:ident $(, $n:expr)?) => {{
            let start = Instant::now();
            for _ in 0..rounds {
                // SAFETY: the ABI permits in-place calls. The live slice holds
                // exactly the requested number of complete states.
                unsafe { $op(p, p $(, $n)?) };
            }
            start.elapsed().as_nanos()
        }};
    }
    let ns = match (op, batch) {
        ("256", 1) => measure!(areion256),
        ("512", 1) => measure!(areion512),
        ("256-inverse", 1) => measure!(areion256_inverse),
        ("512-inverse", 1) => measure!(areion512_inverse),
        ("256", _) => measure!(areion256_many, batch),
        ("512", _) => measure!(areion512_many, batch),
        ("256-inverse", _) => measure!(areion256_inverse_many, batch),
        ("512-inverse", _) => measure!(areion512_inverse_many, batch),
        _ => unreachable!(),
    };
    let mut hex = String::with_capacity(2 * len);
    for &b in buf.iter() {
        write!(hex, "{b:02x}").unwrap();
    }
    println!("{} {ns} {hex}", batch as u64 * rounds as u64);
}
