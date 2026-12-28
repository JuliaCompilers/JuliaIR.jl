# LowerPTLS

[`JuliaIR.LowerPTLSPass`](@ref) (`jl-lower-ptls`) replaces `julia.get_pgcstack()`
with code to find the current task's GC stack. Functions callable from C use
`julia.get_pgcstack_or_new()` so they can also adopt a foreign thread. The source
of the GC stack depends on the function and compilation mode.

- **Argument.** Use the `swiftself` argument through Julia 1.12 or the argument
  with the `gcstack` attribute since Julia 1.13.
- **JIT through Julia 1.14.0-beta2.** For ELF TLS with a known offset (`jl_tls_offset`
  other than -1), read the thread pointer and load at that offset. Julia 1.14
  also loads directly on AArch64 macOS, using the pthread key to index the array
  at `tpidrro_el0`. Other targets call the runtime getter. Through Julia 1.13
  the call embeds its address and, on Darwin, passes the TLS key. Julia 1.14
  uses the symbol `jl_get_pgcstack_resolved`.
- **System and package images.** The loader fills in `jl_pgcstack_func_slot`,
  `jl_pgcstack_key_slot` (Darwin) and `jl_tls_offset` (renamed `jl_image_tls_offset`
  in Julia 1.14). Where direct access is possible, use the offset if available
  and fall back to the getter otherwise. The missing offset changed from 0 to -1
  in Julia 1.14 because 0 is valid on RISC-V.
- **JIT since Julia 1.14.0-rc1.** Use the imaging strategy and link to variables in the
  runtime (JuliaLang/julia#64648). The code can run in another process.

For `julia.get_pgcstack_or_new`, the code then checks whether the thread has a GC stack
(the branch weights make it likely), and if not, calls the runtime to adopt the thread
(`ijl_adopt_thread`, or `ijl_autoinit_and_adopt_thread` from 1.12 on, which also starts
the runtime). A thread that had a GC stack switches to the GC-unsafe state, with a
safepoint if it was GC-safe (on 1.11 always). Unless the function returns tracked
pointers, every return then restores the GC state the thread had on entry, GC-safe for an
adopted thread (followed by a safepoint from 1.12 on). None of this happens for a call
whose result is unused (it is removed) or in a function that receives the GC stack as an
argument.

`jlopt` also accepts `LowerPTLSPass`, `LowerPTLSPass<imaging>` and
`LowerPTLSPass<no-imaging>`.

## Options and runtime facts

| Option | Keyword | Meaning |
|--------|---------|---------|
| `imaging` | `imaging` | imaging mode instead of JIT mode |
| `tls-getters` | `tls_getters` | always call the getter in JIT mode (Julia 1.14 and later, like the C++) |
| `tls-elf-support=yes\|no` | `tls_elf_support` (`true` or `false`) | whether the runtime uses ELF TLS (imaging mode; from Julia 1.14 on also JIT mode, outside Darwin) |
| `tls-offset=N` | `tls_offset` | the GC stack's offset from the thread pointer, or -1 (JIT mode, up to 1.14.0-beta2) |
| `pgcstack-getter=0x...` | `pgcstack_getter` | the getter's address in the process (JIT mode, up to 1.13) |
| `pgcstack-key=0x...` | `pgcstack_key` | the key of the GC stack's thread-local variable (Darwin) |
| `task-gcstack=N`, `task-ptls=N`, `tls-safepoint=N`, `tls-gc-state=N` | same, with `_` | the offsets of the task and thread-local state fields (`julia.get_pgcstack_or_new`) |

The facts left unspecified are [runtime facts](runtime.md) of the running Julia, read
when a module needs them (never when it doesn't call a getter) and never stored in the
precompiled package; options that aren't given are `nothing`. The offset may be negative, and the
addresses are written in hexadecimal or decimal (see [`JuliaIR.option`](@ref)). Like the
C++ pass, JIT mode produces code for the process that runs the pass: the addresses and the
offset are the running Julia's, whatever the module's target.

## What changes between Julia versions

The differences between versions are fields of `JuliaIR.Dialect`:

| Behaviour | 1.10 | 1.11 | 1.12 | 1.13 | 1.14 and later |
|-----------|------|------|------|------|--------|
| the GC stack argument (`ptls_stack_argument`) | `swiftself` | `swiftself` | `swiftself` | `"gcstack"` | `"gcstack"` |
| RISC-V's thread pointer (`ptls_riscv_tp`) | no | no | yes | yes | yes |
| thread adoption (`ptls_adopt_thread`) | `ijl_adopt_thread` | `ijl_adopt_thread` | `ijl_autoinit_and_adopt_thread` | same | same |
| the result of thread adoption is `noundef` (`runtime_noundef_results`) | no | no | no | no | from 1.15 on |
| the image's TLS offset (`ptls_image_offset_slot`) | `jl_tls_offset` | same | same | same | `jl_image_tls_offset` |
| the JIT getter (`ptls_jit_getter`) | address | address | address | address | `jl_get_pgcstack_resolved` (up to 1.14.0-beta2); the runtime's variables, like imaging mode (from 1.14.0-rc1 on, JuliaLang/julia#64648) |
| the image's TLS offset when there is none (`ptls_image_offset_none`) | 0 | 0 | 0 | 0 | -1 |
| the thread pointer on Darwin (`ptls_darwin_tls`) | where ELF TLS is used | same | same | same | AArch64 only, through the pthread keys |
| entry safepoint condition (`gc_state_condition`) | `and` | `or` | `old != new` | `old != new` | `old != new` |
| safepoint after restoring the GC state (`ptls_exit_safepoint`) | no | no | yes | yes | yes |

## Differences from the C++ pass

- The address of the safepoint page is loaded with an atomic (`monotonic`) load, as from
  Julia 1.13 on (JuliaLang/julia#58828): from Julia 1.11 on, other threads change it
  while the thread runs (to suspend and resume it), so the plain load of the C++ of 1.11
  and 1.12 is a data race. Julia 1.10 changes it only when handling a fatal signal; the
  port loads it the same way there.
- The GEP that adds the TLS offset to the thread pointer is `inbounds`, as from Julia 1.12
  on (JuliaLang/julia#55682); the C++ of 1.10 and 1.11 leaves it out. The flag only tells
  LLVM what the runtime already guarantees, so the port sets it on every version.
- From Julia 1.11 on, the GC stack argument that replaces a getter call takes the call's
  name. Nothing looks the name up, so the port does this on every version.
- Julia 1.12's C++ pass skips the entry safepoint exactly when it is needed (when a thread
  enters Julia from the GC-safe state; fixed in 1.13 by JuliaLang/julia#62636). The port
  uses 1.13's condition for 1.12.
- The 1-byte GC state is stored with `align 1`; the C++ claims the alignment of a pointer,
  which the field doesn't have on 1.10 to 1.13.
- Loads and GEPs of the task and thread-local state use the module's data layout
  (pointer size and alignment), where the C++ uses the host's. This matters only for a
  module of another word size than the host's (i686 on x86-64).
- The C++ reaches `llvm_unreachable` for an architecture it can't read the thread
  pointer of (release builds emit x86 assembly instead). The port throws a
  `JuliaIR.LowerPTLSError` naming the triple, only where the code would read the thread
  pointer: the getter works on any target. RISC-V's thread pointer is known from 1.12
  on, like in the C++.
- A module without a triple is for the running Julia's host (the C++ falls into the same
  unreachable).
- A getter used other than as the function of a `call` (as a value, or by an `invoke`),
  which crashes the C++ or makes it emit invalid IR, is rejected before anything changes,
  and so is a `julia.get_pgcstack_or_new` call that doesn't dominate every return of its
  function where the GC state is restored there (functions that don't return tracked
  pointers; the code to restore the state needs it; Julia's code generator always calls
  it in the entry block).
- A `julia.get_pgcstack_or_new` call of another type than the getter's is rejected
  before anything changes when the module doesn't declare the function that adopts
  threads: the C++ declares that function with the getter's type and switches the call
  to it, which makes the call invalid IR.
- In imaging mode, a module that declares the image's variables already uses those
  declarations (the C++ adds new ones with suffixed names, which the loader doesn't
  fill in); a declaration of another type or kind (a function, an alias, a thread-local
  variable) is an error, as is a declaration of the function that adopts threads with
  another type than the getter's. New declarations are in
  the data layout's address space for globals, like the C++'s.
- `tls-getters` is rejected before Julia 1.14, which doesn't have it.
