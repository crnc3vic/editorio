// EditorioCore — plugin engine
//
// A plugin is one Luau script (`main.lua`). It runs in its own virtual machine with
// no files, no network and no way to load native code. The engine never touches the
// disk or the document: it takes a request, runs the script and returns a reply that
// the app applies.
//
// What the engine guarantees, whatever the script does:
//   - it returns soon after the time limit (`limits`),
//   - it stays under the memory limit,
//   - it reaches only the functions listed in `api`.

mod api;
mod editor;
mod engine;
pub mod ffi;
mod limits;
mod storage;
mod text;

pub use engine::{Answer, Engine, Reply, Request};

#[cfg(test)]
mod tests;
