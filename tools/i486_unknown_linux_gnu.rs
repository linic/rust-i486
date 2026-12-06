use crate::spec::Target;

// Added by https://github.com/linic/rust-i486 (tools/add-i486-target.sh), not part of upstream Rust.
// i586-unknown-linux-gnu (i686-unknown-linux-gnu without SSE) lowered to the i486. LLVM's
// "i486" CPU and "pentium" CPU differ by CMPXCHG8B, the only way an x86 CPU can do a 64-bit
// atomic operation. The i486 does not have it, so AtomicU64/AtomicI64 do not exist on this
// target (target_has_atomic = "64" is false), as on powerpc-unknown-linux-gnu.
pub(crate) fn target() -> Target {
    let mut base = super::i586_unknown_linux_gnu::target();
    base.cpu = "i486".into();
    base.max_atomic_width = Some(32);
    base.llvm_target = "i486-unknown-linux-gnu".into();
    base.metadata = crate::spec::TargetMetadata {
        description: Some("32-bit Linux on i486, no 64-bit atomics (kernel 3.2, glibc 2.17+)".into()),
        tier: Some(3),
        host_tools: Some(true),
        std: Some(true),
    };
    base
}
