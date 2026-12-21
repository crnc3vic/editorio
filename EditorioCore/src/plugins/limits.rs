// EditorioCore — plugin limits
//
// The time limit costs a running script nothing: Luau has no interrupt installed
// until the watchdog arms it. From then on every loop, call and return in the script
// raises an error, so a script that catches the first one cannot carry on either.

use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::mpsc;
use std::sync::{Arc, OnceLock};
use std::time::Duration;

use mlua::{Error, InterruptHandle, Lua};

/// Memory for one plugin's virtual machine.
pub const MEMORY_BYTES: usize = 256 * 1024 * 1024;
/// The largest text that a plugin may leave in the document.
pub const TEXT_BYTES: usize = 64 * 1024 * 1024;
pub const STORAGE_BYTES: usize = 1024 * 1024;
const STACK_BYTES: usize = 16 * 1024 * 1024;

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
            Err(Error::runtime("the plugin took too long"))
        });
        let _ = own.set(handle.clone());
        Watchdog { handle, expired }
    }

    /// Runs `work` on a thread of its own and stops the script at `limit`. The flag says
    /// whether that happened. The thread has a large stack: a deeply nested script would
    /// overflow the small one of a dispatch queue and take the app down.
    pub fn guard<T: Send>(
        &self,
        limit: Duration,
        work: impl FnOnce() -> T + Send,
    ) -> Option<(T, bool)> {
        self.expired.store(false, Ordering::Release);
        let result = std::thread::scope(|scope| {
            let (done, wait) = mpsc::channel::<()>();
            let worker = std::thread::Builder::new()
                .name("plugin".into())
                .stack_size(STACK_BYTES)
                .spawn_scoped(scope, move || {
                    let _done = done;
                    work()
                })
                .ok()?;
            if wait.recv_timeout(limit) == Err(mpsc::RecvTimeoutError::Timeout) {
                self.expired.store(true, Ordering::Release);
                self.handle.arm();
            }
            worker.join().ok()
        });
        self.handle.disarm();
        let expired = self.expired.swap(false, Ordering::AcqRel);
        result.map(|value| (value, expired))
    }
}
