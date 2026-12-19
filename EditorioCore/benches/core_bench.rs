use criterion::{criterion_group, criterion_main, Criterion};
use editorio_core::block_index::BlockIndex;

fn bench_block_index_build(c: &mut Criterion) {
    // Generate a synthetic markdown document
    let mut doc = String::with_capacity(1_000_000);
    for i in 0..10_000 {
        if i % 100 == 0 {
            doc.push_str(&format!("# Heading {}\n\n", i / 100));
        } else if i % 10 == 0 {
            doc.push_str("```rust\nfn example() {}\n```\n\n");
        } else {
            doc.push_str(
                "This is a paragraph with some text content for benchmarking purposes.\n\n",
            );
        }
    }

    c.bench_function("block_index_build_1mb", |b| {
        b.iter(|| BlockIndex::build(&doc))
    });
}

fn bench_block_index_query(c: &mut Criterion) {
    let mut doc = String::with_capacity(1_000_000);
    for i in 0..10_000 {
        if i % 100 == 0 {
            doc.push_str(&format!("# Heading {}\n\n", i / 100));
        } else {
            doc.push_str("Paragraph content for testing viewport queries.\n\n");
        }
    }
    let index = BlockIndex::build(&doc);
    let mid = doc.len() / 2;

    c.bench_function("block_index_query_viewport", |b| {
        b.iter(|| index.blocks_in_range(mid, mid + 4096))
    });
}

criterion_group!(benches, bench_block_index_build, bench_block_index_query);
criterion_main!(benches);
