# Runtime facts

Lowering a call to Julia's runtime can require information missing from the IR.
For example, LowerPTLS needs the offset of the thread-local state in the current
task. The ports query the running Julia for such facts. Target properties still
come from the module. Its triple determines whether `setjmp` takes a `savemask`
argument.

```@example
using JuliaIR
rt = JuliaIR.runtime_layout(JuliaIR.Dialect(VERSION))
(rt.task_ptls, rt.handler_size)
```

## Where the facts come from

[`JuliaIR.runtime_layout`](@ref) resolves each fact on first use. A GPU module
without runtime operations needs no runtime queries.

1. An explicit pass option takes precedence, including zero. For example, use
   `jl-lower-ptls<tls-offset=-8>` or
   `jl-lower-exc-handlers<handler-size=264;setjmp=__sigsetjmp>`.
   Pass constructors use `nothing` for unspecified options. Alignments must be
   positive powers of two. See [`JuliaIR.option`](@ref) for the syntax.
2. Otherwise, JuliaIR queries the running Julia for its own dialect.
3. If the fact is unavailable or belongs to another dialect,
   [`JuliaIR.RuntimeError`](@ref) names the missing fact and its override.

## How they are read

Julia doesn't export most of these facts: `jl_task_t`'s runtime fields and
`jl_tls_states_t` aren't Julia types, so `fieldoffset` doesn't reach them. Each fact is
read the first time a pass needs it, once per process:

| Facts | Read from |
|-------|-----------|
| `task_gcstack`, `task_ptls` | the runtime's `jl_task_gcstack_offset` and `jl_task_ptls_offset` |
| `task_eh` | the field of the current task that changes inside a `try` and is restored after it |
| `tls_gc_state` | the byte of the thread-local state that becomes `JL_GC_STATE_SAFE` across `jl_gc_safe_enter` |
| `tls_elf_support`, `tls_offset` | the runtime's `jl_tls_elf_support` and `jl_tls_offset` |
| `pgcstack_getter`, `pgcstack_key` | the runtime's `jl_pgcstack_getkey` |
| `tls_safepoint` | the code Julia generates for `GC.safepoint()`: the safepoint load from the thread-local state |
| `handler_size`, `handler_align`, `setjmp` | the code Julia generates for a `try`: the stack buffer that `setjmp` is called on (lowered by Julia's LowerExcHandlers up to Julia 1.12, emitted by its code generator later) |
| `task_reset_ctx`, `reset_ctx_*` | the code Julia generates for `Base.@cancel_check` (Julia 1.15 and later) |
| `smalltag_shift` | the header of a boxed `Int64`, whose small type tag is a field of `Int64.flags` |
| `max_small_tag` | the code Julia generates for `typeof` of an object of unknown type: the bound below which a tag indexes `jl_small_typeof` |
| `task_world_age` | the field of the current task that `Core._call_in_world` sets to the world it calls in |
| `cfunction_cache`, `cfuncdata_size` | the code Julia generates for a `@cfunction` (Julia 1.12 and later): the arguments of its call of `jl_get_abi_converter` |

For code probes, JuliaIR parses the output of `code_llvm` in a context belonging
to Julia's LLVM, then restores the caller's library. If the IR has an unexpected
shape, a `RuntimeError` shows the offending code.

FinalLowerGC calls [`JuliaIR.gc_pool_class`](@ref) to query `jl_gc_classify_pools`
for each allocation size. See [pool size classes](final_lower_gc.md#Pool-size-classes).
Tests compare facts with independent observations where possible and with reference
values for each Julia version on x86-64 Linux.

The runtime library's load address affects `tls_offset`. A value of -1 disables direct
access, as on macOS and Windows. Both `pgcstack_getter` and `pgcstack_key` are process
addresses. Code that embeds these values, such as [LowerPTLS](lower_ptls.md) in JIT
mode, works only in the compiling process. JuliaIR clears cached facts before writing
the package image.

## The JIT's target

What Julia's JIT compiles for is not a runtime fact, but CPUFeatures needs it as the
default target: its answers up to Julia 1.13 (read from the code Julia generates for
`Core.Intrinsics.have_fma`), and its CPU, features and triple from Julia 1.14 on
(`jl_get_llvm_target` and `JLJITGetTripleString`, see [`JuliaIR.jit_target`](@ref)). They
are read the same way, once per process. The pass options that replace them describe a
target rather than name a fact (`target_cpu`, `target_features`, `target_machine`); see
[CPUFeatures](cpu_features.md).
