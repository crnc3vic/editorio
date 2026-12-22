// EditorioCore — plugin limits
//
// The time limit costs a running script nothing: Luau has no interrupt installed
// until the watchdog arms it. From then on every loop, call and return in the script
// raises an error, so a script that catches the first one cannot carry on either.
// No interrupt runs inside a function written in Rust: one that loops calls `go_on`.

use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::mpsc;
use std::sync::{Arc, OnceLock};
use std::time::Duration;

use mlua::{Error, InterruptHandle, Lua, Result};

/// Memory for one plugin's virtual machine.
pub const MEMORY_BYTES: usize = 256 * 1024 * 1024;
/// The largest text that a plugin may leave in the document.
pub const TEXT_BYTES: usize = 64 * 1024 * 1024;
pub const STORAGE_BYTES: usize = 1024 * 1024;
const STACK_BYTES: usize = 16 * 1024 * 1024;
/// How long a script may take to notice that its time is up. Only one search over a large
/// text with a pattern made to be slow takes longer: nothing can interrupt it.
const GRACE: Duration = Duration::from_secs(3);

pub enum Run<T> {
    /// The result, and whether the time was up.
    Ended(T, bool),
    Failed,
    /// It still runs and holds the virtual machine: whoever touches that waits for it.
    Lost,
}

/// The flag of the watchdog, for the functions written in Rust.
struct Expired(Arc<AtomicBool>);

fn too_long() -> Error {
    Error::runtime("the plugin took too long")
}

/// An error once the time is up.
pub fn go_on(lua: &Lua) -> Result<()> {
    match lua.app_data_ref::<Expired>() {
        Some(expired) if expired.0.load(Ordering::Acquire) => Err(too_long()),
        _ => Ok(()),
    }
}

/// An error when a text would become larger than a document may be. Asked before it is
/// built: the memory of this side is not in the limit of the virtual machine.
pub fn fits(bytes: usize) -> Result<()> {
    if bytes > TEXT_BYTES {
        return Err(Error::runtime("the text would become larger than 64 MB"));
    }
    Ok(())
}

pub struct Watchdog {
    handle: InterruptHandle,
    expired: Arc<AtomicBool>,
}

impl Watchdog {
    pub fn install(lua: &Lua) -> Self {
        let expired = Arc::new(AtomicBool::new(false));
        let own: Arc<OnceLock<InterruptHandle>> = Arc::new(OnceLock::new());
        let (seen, again) = (expired.clone(), own.clone());
        let handle = lua.set_interrupt_oneshot(move |_| {
            if !seen.load(Ordering::Acquire) {
                return Ok(mlua::VmState::Continue);
            }
            // Arm the next one first: `pcall` may catch this error.
            if let Some(handle) = again.get() {
                handle.arm();
            }
            Err(too_long())
        });
        let _ = own.set(handle.clone());
        lua.set_app_data(Expired(expired.clone()));
        Watchdog { handle, expired }
    }

    /// Runs `work` on a thread of its own and stops the script at `limit`. The thread has a
    /// large stack: a deeply nested script would overflow the small one of a dispatch queue
    /// and take the app down.
    pub fn guard<T: Send + 'static>(
        &self,
        limit: Duration,
        work: impl FnOnce() -> T + Send + 'static,
    ) -> Run<T> {
        self.expired.store(false, Ordering::Release);
        let (done, wait) = mpsc::channel();
        let worker = std::thread::Builder::new()
            .name("plugin".into())
            .stack_size(STACK_BYTES)
            .spawn(move || {
                let _ = done.send(work());
            });
        if worker.is_err() {
            return Run::Failed;
        }
        let mut result = wait.recv_timeout(limit);
        if matches!(result, Err(mpsc::RecvTimeoutError::Timeout)) {
            self.expired.store(true, Ordering::Release);
            self.handle.arm();
            result = wait.recv_timeout(GRACE);
        }
        if matches!(result, Err(mpsc::RecvTimeoutError::Timeout)) {
            return Run::Lost;
        }
        self.handle.disarm();
        let expired = self.expired.swap(false, Ordering::AcqRel);
        match result {
            Ok(value) => Run::Ended(value, expired),
            Err(_) => Run::Failed,
        }
    }
}
