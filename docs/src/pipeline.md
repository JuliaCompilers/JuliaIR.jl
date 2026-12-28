# Julia's optimization pipeline

[`JuliaIR.optimize!`](@ref) runs the optimization pipeline for the running Julia.
It follows `buildPipeline` in Julia's `src/pipeline.cpp`. Like [`JuliaIR.Pass`](@ref),
it uses Julia's C++ passes on Julia's LLVM and the ports on other libraries.

```@example
using JuliaIR, LLVM, LLVM.IR, LLVM.Passes

Context(; opaque_pointers=true) do ctx
    ir = "define i32 @sum() { %s = add i32 1, 2 ret i32 %s }"
    @dispose mod=parse(LLVM.Module, ir) begin
        JuliaIR.optimize!(mod; level=2, ports=true)
        string(mod)
    end
end
```

Use `JuliaIR.pipeline(; level=3, ports=true)` to inspect the pipeline text. To
append the pipeline to a pass builder `pb`, call `JuliaIR.register!(pb)` and
`JuliaIR.build_pipeline!(pb; level=2)` with the same `ports` setting.
`jlopt` expands `julia` and `julia<...>` using the ports.

## Options

The options are those of Julia's `OptimizationOptions` (`src/jitlayers.h`), with the same
defaults, and the pipeline element's syntax: `julia<level=3;no_cleanup;dump_native>`.
Julia 1.10 has `lower_intrinsics`, `dump_native`, `external_use` and `llvm_only`; 1.11
adds `always_inline`, `enable_early_simplifications`, `enable_early_optimizations`,
`enable_scalar_optimizations`, `enable_loop_optimizations`, `enable_vector_pipeline`,
`remove_ni`, `cleanup` and `warn_missed_transformations`; 1.14 adds the sanitizer
options. Unlike Julia, JuliaIR rejects:

- options that the running Julia's pipeline doesn't have, and `no_level`;
- `sanitize_memory`, `sanitize_thread` and `sanitize_address` set to true (only stock
  Julia builds are supported, which have none of the sanitizers);
- `no_remove_ni` while lowering intrinsics, which fails an assertion in Julia's C++.

The level is clamped to 0–3, like Julia does.

## Alias analyses

[`JuliaIR.optimize!`](@ref) calls `JuliaIR.alias_analyses!(pb, level)` to use the
target machine's alias analyses at every level. At level 2 and above it also uses
LLVM's basic, scoped no-alias and type-based analyses. Pipeline text cannot specify
these choices. Both `opt` and `jlopt` use LLVM's defaults at every level.

## Target

Since Julia 1.14 the JIT passes its target machine to [CPUFeatures](cpu_features.md).
Use `JuliaIR.optimize!(mod, tm; ports=true)` to do the same. The C++ pass registered
by Julia's pipeline parser cannot accept a target machine. With `opt -passes=julia`,
functions without a `target-cpu` use the generic CPU. In `jlopt`, `-mcpu` and
`-mattr` also configure CPUFeatures.

## Assert builds

Julia 1.11 and later, when built with assertions (such as the `+assert` nightlies that
juliaup installs), start the pipeline by verifying the IR: the strong GCInvariantVerifier
(unless `llvm_only`) and LLVM's verifier, after the `BeforeEarlySimplification` marker.
The pipeline built by a Julia with assertions does the same. Julia 1.10 only does so in
debug builds.

## Recipes

Each Julia version has its own recipe (`src/pipeline/julia-1.*.jl`), written stage by
stage like that version's `pipeline.cpp`; a stage that a version didn't change is the
previous version's. The recipe is chosen by the running Julia's version:

| Julia | Recipe | Changes to the stages, compared with the previous recipe |
|:------|:-------|:-------------------------------------------------------|
| 1.10 | `Recipe{10}` | FinalLowerGC is a module pass; no GlobalsAA or GlobalDCE in the early optimizations; no RemoveJuliaAddrspaces; `sroa<preserve-cfg>` at level 1 |
| 1.11 | `Recipe{11}` | the options of 1.11; GlobalsAA and GlobalDCE; FinalLowerGC is a function pass; RemoveJuliaAddrspaces after LowerPTLS; `sroa<modify-cfg>` at level 1 |
| 1.12 | `Recipe{12}` | InferFunctionAttrs; no level-1 scalar optimizations; DSE before GVN after the GC lowering; no CombineMulAdd |
| 1.13 | `Recipe{13}` | SROA modifying the CFG, EarlyCSE and GlobalOpt in the early simplifications; eagerly invalidating function pass manager; a single loop pass manager with MemorySSA; `vector-combine<early>`; ExpandAtomicModify; from 1.13.4 on, IRCE with cleanup after the loop passes' cleanup, and SimplifyCFG before SLP vectorization |
| 1.14 | `Recipe{14}` | no CGSCC pass manager; a full unroll of small loops before IRCE; EarlyCSE instead of GVN after the GC lowering; alignment inference after the intrinsic lowering; float2int and lower-constant-intrinsics in the vectorization; no sanitizers (stock builds); from the release-1.14 build 1.14.0-beta2.81 on, InstSimplify instead of InstCombine after the loop passes at level 0, and from 1.14.0-beta2.149 on, CorrelatedValuePropagation also before the early JumpThreading |
| 1.15 | `Recipe{15}` | CancellationLowering before LateLowerGCFrame (Julia 1.14 reverted it before its release); EarlyCSE with a fresh MemorySSA before IndVarSimplify |

A Julia newer than the newest recipe uses it until its pipeline changes.

How a pass is written in pipeline text depends on the LLVM that is loaded; spelling
helpers take care of that (for example, LLVM 15 has no CFG option for SROA, and
InstCombine verifies its fixpoint from LLVM 18 on unless told not to).

## Marker passes

Julia's pipeline brackets its stages by marker passes that do nothing, such as
`BeforeLICM` or `AfterVectorization`, so that LLVM's instrumentation can name them
(`-print-before=BeforeLICM`). `JuliaIR.register!` registers them under the same names.

## Differences from Julia's pipeline

The rebuilt pipeline prints like Julia's (as `print_pipeline` shows them), except:

- Julia adds pass managers that are empty (a CGSCC pass manager below level 2 up to
  1.13), which pipeline text can't express; the rebuilt pipeline leaves them out. Julia
  1.13 also builds a function pass manager that it never adds.
- The IRCE with cleanup of Julia 1.13.4 and later is a pass of its own,
  `jl-irce-with-cleanup`, where Julia's has no name.
- Julia's loop pass managers don't use BlockFrequencyInfo. Written as pipeline text
  (`loop-mssa(...)`), a loop pass manager that runs SimpleLoopUnswitch does on the LLVM
  versions whose pipeline parser enables it for that pass; this only makes a difference
  for code with profile data. And the target library info comes from the module's triple
  rather than the target machine's.
- `vector-combine<early>` (Julia's `VectorCombinePass(/*TryEarlyFoldsOnly=*/true)`)
  prints like the other `vector-combine`.
- Julia's pipeline invokes the callbacks of LLVM's extension points; JuliaIR's doesn't,
  as Julia registers none for its pipeline element.

## Testing

`test/pipeline.jl` compares the printed pipeline with Julia's `julia<...>` element at
every level, alone and with each option toggled, both with Julia's C++ passes and with
the ports. The upstream fixture `pipeline-prints.ll` runs in `jlopt`, as do derived
copies of `pipeline-o*.jl`, which run the pipeline on the unoptimized IR of Julia's code
generator in `jlopt` (for the host CPU, like Julia's JIT) instead of in Julia. On the
latest release and master, the differential test compares the whole pipeline at every
level with Julia's on the modules of its corpus.
