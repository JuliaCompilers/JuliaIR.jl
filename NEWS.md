# JuliaIR.jl release notes

## v0.4.1

- The constructors of passes are no longer invalidated by packages that add methods to
  `convert(::Type{String}, x)`, `show(::IO, ::Type)` or `>=` for their own types.
- `JuliaIR.register!` is no longer invalidated by packages that add methods to `Int`,
  `UInt`, `all` or `show(::IO, ::Type)` for their own types.
- Support Julia 1.14.0-rc1 and later: LowerPTLS reads the GC stack through the runtime's
  variables in JIT mode (JuliaLang/julia#64648), and CorrelatedValuePropagation also runs
  before the early JumpThreading (JuliaLang/julia#65654).
- Follow Julia master: the runtime's functions that allocate objects or adopt threads
  return `noundef` values on Julia 1.15.
- On all versions, derived pointers can be loaded from constant memory
  (JuliaLang/julia#65389), and LateLowerGCFrame assigns the frame slots of allocas in the
  order in which it discovers them (JuliaLang/julia#65817).
- AllocOpt no longer splits an object if a `memset` sets only a part of a reference
  (JuliaLang/julia#66184).

## v0.4.0

- **Breaking change.** `LateLowerGCPass` no longer accepts `slot_resets`,
  `frame_elision`, `root_allocas_first`, `prologue_store_elision`,
  `fresh_barrier_elision` or `extract_simplify`. `FinalLowerGCPass` no longer
  accepts `skip_unused`, `debugloc_next` or `frame_slot_bytes`. These switches
  reproduced older C++ output. The ports now apply the fixes on all versions.
- AllocOpt keeps stack slots live across overlapping GC preserves.
- LateLowerGCFrame roots objects used only in pointer comparisons across safepoints
  (JuliaLang/julia#65680).
- On targets with a separate stack address space, AllocOpt stores generic pointers
  in `Memory` headers and casts derived pointers after computing their addresses.
  LateLowerGCFrame preserves the address space of stack roots.
- DemoteFloat16 leaves `fneg` intact so negating a signaling NaN only flips its sign.
- RemoveAddrspaces preserves references to blocks in functions cloned later.

## v0.3.0

- Breaking: `JuliaIR.llvm_type`, `JuliaIR.isboxed`, `JuliaIR.isghosttype` and the
  deprecated `JuliaIR.julia_type` are removed in favor of LLVM.jl's `LLVM.Interop`, which
  lowers Julia types in a context of any LLVM library from LLVM.jl 10.8 on: use
  `convert(LLVMType, T; allow_boxed)`, `LLVM.Interop.isboxed` and
  `LLVM.Interop.isghosttype`. `JuliaIR.check_layout` and the calling-convention queries
  (`deserves_argbox` and friends) remain.
- Breaking: `jlopt` no longer runs Julia's C++ passes: its `-map-julia-passes` option and
  the `JULIAIR_MAP_PASSES` environment variable are removed, and Julia's pass names and
  pipelines always run the ports. To run Julia's own passes, use LLVM's `opt` with
  `--load-pass-plugin=libjulia-codegen`. Running the C++ passes in-process
  (`Pass(...; ports=false)`, `register!` and `CPP_PASSES`) remains.
- Breaking: the experimental `(pm, p::JuliaPipeline)` methods of the stages of the
  rebuilt pipeline (`early_simplification!` and the others) are removed; build the whole
  pipeline with `JuliaIR.build_pipeline!`.
- Breaking: `JuliaIR.runtime_layout` and `JuliaIR.runtime_fact` no longer take a module,
  which they didn't use: `runtime_layout(dialect; facts...)`,
  `runtime_layout(opts::PassOptions)` and `runtime_fact(dialect, name; facts...)`.
- Require LLVM.jl 10.11.
- Fixes and improvements to the ports now apply to every Julia version, not only to the
  version that made them upstream; only differences in the IR or runtime contract stay
  version-specific. On Julia 1.10 to 1.13 this changes, among others, how LateLowerGCFrame
  resets dead frame slots, addresses and orders them, and elides frames without a later
  safepoint and write barriers on fresh objects, and how AllocOpt lays out and zeroes its
  stack memory.
- FinalLowerGC offsets GC frame slots with the GEP index type of the frame's address
  space, like Julia, which matters on data layouts whose index width is narrower than the
  pointer width.
- Follow the backports of Julia 1.13.5 and 1.14.0-beta2, among them InstSimplify at `-O0`
  on the release-1.14 branch.
- A precompilation workload runs the main paths of every port, which lowers the latency of
  the first compilation.
- With a Julia built with assertions, the rebuilt pipeline starts with the GC invariant
  verifier and LLVM's verifier, like Julia's.
- `jlopt` gives a module without a data layout that of its target machine, and normalizes
  the triple of `-mtriple`, like `opt`.

## v0.1.4

- Require LLVM.jl 10.7, and use its newer APIs (dominator-tree nodes, non-folding
  instruction constructors, module-flag behaviors and others) instead of emulating them.
- AllocOpt walks the dominator tree from each `gc_preserve_begin` to find the blocks of its
  region, like the C++, which changes where lifetimes end when preserves overlap.
- Builders positioned at a debug intrinsic take their debug location from the next
  instruction on LLVM 18 and later, like C++'s `IRBuilder`, so LowerPTLS no longer gives
  the code after a `julia.get_pgcstack_or_new` the line of a following `dbg.value`.

## v0.1.3

- Require LLVM.jl 10.6, and call the LLVM APIs that Julia's C++ passes call instead of
  emulating them, which brings several edge cases in line with the C++.
- LateLowerGCFrame: calls that only write `errno` or target memory are safepoints (LLVM 21
  and later); allocation sizes are zero-extended to the size parameter of
  `julia.gc_alloc_bytes`; the `dereferenceable` bytes of a lowered allocation also come
  from the callee (LLVM 17 and later); type tags take their alignment from LLVM.
- RemoveJuliaAddrspaces moves function bodies instead of cloning them on Julia 1.15, like
  Julia, also with a custom address space mapping.
- PropagateJuliaAddrspaces adopts JuliaLang/julia#63992.

## v0.1.2

- Fix RemoveJuliaAddrspaces on Julia 1.15 for code with inline assembly, which made LLVM
  builds with assertions abort.

## v0.1.1

- Follow Julia 1.13.4, which backported the zeroing of new objects in LateLowerGCFrame
  and IRCE with cleanup in the pipeline (from 1.13.4 on).
- Follow Julia 1.14.0-beta1: cancellation (CancellationLowering, reset regions and the
  reset-safe allocation functions) is now a feature of Julia 1.15, as 1.14 reverted it;
  the `julia.gc_alloc_memory` intrinsic, the elision of write barriers on fresh objects
  and the alignment inference after the GC lowering are now features of 1.14.
- Port the changes of Julia 1.14 and master to the passes: AllocOpt's search for the
  last use, a variable zeroing flag of `julia.gc_alloc_memory`, LateLowerGCFrame's
  coalesced slot resets and local slot addresses, LowerPTLS's thread-local storage on
  RISC-V and macOS, and on 1.15 FinalLowerGC's write barriers for permanent objects,
  LowerPTLS's lowering of JIT code through the runtime's variables, CancellationLowering's
  relaxed region closing and pure intrinsics, the store forwarding before IndVarSimplify
  in the pipeline, and RemoveJuliaAddrspaces's order of uses (Julia moves function bodies
  instead of cloning them).
- Pin the upstream fixtures of Julia 1.10.13, 1.13.4 and 1.14.0-beta1.

## v0.1.0

- Port Julia's LLVM passes and optimization pipelines for Julia 1.10 through 1.15
  using LLVM.jl, including support for standalone LLVM libraries and opaque pointers.
- Provide `jl-late-gc-cleanup` for code without Julia's runtime, with explicit input
  validation, and Julia-to-LLVM type lowering for independent LLVM contexts.
- Provide the `jlopt` driver, upstream pass fixtures, and differential comparisons
  against Julia's C++ passes. Document intentional differences for each pass.
