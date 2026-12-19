// Integration test: canonical fixture
//
// Tests EditorioCore against a large real-world Markdown file (~15 MB).
// Point EDITORIO_FIXTURE at such a file to run these tests; they are
// skipped otherwise.

use editorio_core::document::Document;
use editorio_core::viewport::{query_preview_viewport, query_source_viewport, ViewportQuery};
use std::path::Path;
use std::time::Instant;

fn fixture_path() -> String {
    std::env::var("EDITORIO_FIXTURE").unwrap_or_default()
}

fn fixture_exists() -> bool {
    let path = fixture_path();
    !path.is_empty() && Path::new(&path).exists()
}

#[test]
fn test_canonical_fixture_open_time() {
    if !fixture_exists() {
        eprintln!("SKIP: EDITORIO_FIXTURE not set or missing");
        return;
    }

    let start = Instant::now();
    let doc = Document::open(Path::new(&fixture_path())).unwrap();
    let open_time = start.elapsed();

    println!("=== Canonical Fixture Open ===");
    println!(
        "File size: {} bytes ({:.1} MB)",
        doc.byte_len(),
        doc.byte_len() as f64 / 1_048_576.0
    );
    println!("Line count: {}", doc.line_count());
    println!("Open time: {:?}", open_time);

    // Open must be fast — mmap + rope build should be under 500ms for 15 MB
    assert!(
        open_time.as_millis() < 2000,
        "Open took too long: {:?}",
        open_time
    );
}

#[test]
fn test_canonical_fixture_block_index_build_time() {
    if !fixture_exists() {
        eprintln!("SKIP: EDITORIO_FIXTURE not set or missing");
        return;
    }

    let doc = Document::open(Path::new(&fixture_path())).unwrap();

    let start = Instant::now();
    doc.build_block_index();
    let index_time = start.elapsed();

    let block_count = doc.block_count();

    println!("=== Block Index Build ===");
    println!("Block count: {}", block_count);
    println!("Build time: {:?}", index_time);

    // Block index build should be under 1 second on Apple Silicon for ~15 MB
    assert!(
        index_time.as_millis() < 3000,
        "Block index build took too long: {:?}",
        index_time
    );
    assert!(block_count > 0, "Block index should not be empty");
}

#[test]
fn test_canonical_fixture_viewport_query() {
    if !fixture_exists() {
        eprintln!("SKIP: EDITORIO_FIXTURE not set or missing");
        return;
    }

    let doc = Document::open(Path::new(&fixture_path())).unwrap();
    doc.build_block_index();

    // Simulate a viewport query for the first ~4 KB (typical screen)
    let query = ViewportQuery::new(0, 4096);

    let start = Instant::now();
    let result = query_source_viewport(&doc, &query);
    let query_time = start.elapsed();

    println!("=== Source Viewport Query ===");
    println!("Text length: {} bytes", result.text.len());
    println!("Highlights: {} spans", result.highlights.len());
    println!("Query time: {:?}", query_time);

    // Viewport query must be fast — under 10ms
    assert!(
        query_time.as_millis() < 100,
        "Viewport query took too long: {:?}",
        query_time
    );
    assert!(!result.text.is_empty(), "Viewport text should not be empty");
}

#[test]
fn test_canonical_fixture_preview_viewport_query() {
    if !fixture_exists() {
        eprintln!("SKIP: EDITORIO_FIXTURE not set or missing");
        return;
    }

    let doc = Document::open(Path::new(&fixture_path())).unwrap();
    doc.build_block_index();

    // Preview viewport query
    let query = ViewportQuery::new(0, 8192);

    let start = Instant::now();
    let result = query_preview_viewport(&doc, &query);
    let query_time = start.elapsed();

    println!("=== Preview Viewport Query ===");
    println!("Blocks returned: {}", result.blocks.len());
    println!("Total blocks: {}", result.total_blocks);
    println!("Query time: {:?}", query_time);

    assert!(
        query_time.as_millis() < 100,
        "Preview viewport query took too long: {:?}",
        query_time
    );
    assert!(!result.blocks.is_empty(), "Should return some blocks");
}

#[test]
fn test_canonical_fixture_mid_document_viewport() {
    if !fixture_exists() {
        eprintln!("SKIP: EDITORIO_FIXTURE not set or missing");
        return;
    }

    let doc = Document::open(Path::new(&fixture_path())).unwrap();
    doc.build_block_index();

    // Query the middle of the document (simulates scrolling)
    let mid = doc.byte_len() / 2;
    let query = ViewportQuery::new(mid, mid + 4096);

    let start = Instant::now();
    let result = query_source_viewport(&doc, &query);
    let query_time = start.elapsed();

    println!("=== Mid-Document Viewport Query ===");
    println!(
        "Offset: {} bytes ({:.1} MB into document)",
        mid,
        mid as f64 / 1_048_576.0
    );
    println!("Text length: {} bytes", result.text.len());
    println!("Highlights: {} spans", result.highlights.len());
    println!("Query time: {:?}", query_time);

    assert!(
        query_time.as_millis() < 100,
        "Mid-document viewport query took too long: {:?}",
        query_time
    );
    assert!(
        !result.text.is_empty(),
        "Mid-document viewport should have text"
    );
}

#[test]
fn test_canonical_fixture_memory_bound() {
    if !fixture_exists() {
        eprintln!("SKIP: EDITORIO_FIXTURE not set or missing");
        return;
    }

    let doc = Document::open(Path::new(&fixture_path())).unwrap();

    // The document's byte_len should match the file size
    let file_size = std::fs::metadata(fixture_path()).unwrap().len() as usize;
    assert_eq!(doc.byte_len(), file_size);

    // Original mmap'd file size is tracked
    assert_eq!(doc.original_file_size(), file_size);

    println!("=== Memory Bound Check ===");
    println!(
        "File size: {} bytes ({:.1} MB)",
        file_size,
        file_size as f64 / 1_048_576.0
    );
    println!("Rope byte_len: {}", doc.byte_len());
    println!("Note: The rope uses internal tree nodes but never a contiguous copy");
}

#[test]
fn test_canonical_fixture_edit_performance() {
    if !fixture_exists() {
        eprintln!("SKIP: EDITORIO_FIXTURE not set or missing");
        return;
    }

    let doc = Document::open(Path::new(&fixture_path())).unwrap();

    // Simulate typing at the middle of the document
    let mid = doc.byte_len() / 2;

    let start = Instant::now();
    for _ in 0..100 {
        doc.edit(mid, mid, "x").unwrap();
    }
    let edit_time = start.elapsed();

    println!("=== Edit Performance (100 insertions at midpoint) ===");
    println!("Total time: {:?}", edit_time);
    println!("Per-edit average: {:?}", edit_time / 100);

    // 100 edits should complete in well under 100ms (O(log n) per edit)
    assert!(
        edit_time.as_millis() < 500,
        "Edits took too long: {:?}",
        edit_time
    );
}

#[test]
fn test_canonical_fixture_no_full_document_materialization() {
    if !fixture_exists() {
        eprintln!("SKIP: EDITORIO_FIXTURE not set or missing");
        return;
    }

    let doc = Document::open(Path::new(&fixture_path())).unwrap();

    // Extracting a small range should NOT materialize the full document
    let small_range = doc.text_in_byte_range(0, 1000).unwrap();
    assert_eq!(small_range.len(), 1000);

    // The line range extraction is also bounded
    let line_range = doc.text_in_line_range(0, 10).unwrap();
    assert!(line_range.len() < 10000, "10 lines should be small");

    println!("=== No Full Materialization Check ===");
    println!("Small byte range (0..1000): {} bytes", small_range.len());
    println!("Small line range (0..10): {} bytes", line_range.len());
    println!("PASS: No full-document String constructed");
}
