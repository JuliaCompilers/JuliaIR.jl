# JuliaIR.jl

Julia emits LLVM IR with its own intrinsics, operand bundles, metadata and GC address
spaces. JuliaIR.jl implements the passes that optimize and lower this IR. It operates
on the output of Julia's code generator, after Julia's SSA optimizer has run.

Julia's C++ passes in `libjulia-codegen` depend on the LLVM that ships with Julia.
The Julia implementations (the *ports*) use [LLVM.jl](https://github.com/JuliaLLVM/LLVM.jl)
and can run on a newer LLVM. For example, the
[GPUCompiler llvmgpu toolchain](https://github.com/JuliaGPU/GPUCompiler.jl/pull/1122)
transfers a linked GPU module to libLLVMGPU as bitcode. Julia 1.10 can then use LLVM 23
for optimization and code generation.

## Run a pass

```@example passes
using JuliaIR, LLVM, LLVM.IR, LLVM.Passes

ir = """target datalayout = "e-i64:64-ni:10:11:12:13" """
Context(; opaque_pointers=true) do ctx
    @dispose mod=parse(LLVM.Module, ir) begin
        run!(JuliaIR.RemoveNIPass(), mod)
        string(mod.datalayout)
    end
end
```

[`JuliaIR.RemoveNIPass()`](@ref JuliaIR.RemoveNIPass) selects the implementation when
you construct the pass. On Julia's LLVM it selects the C++ pass. On another library
it selects the port. Use `ports=true` to request the port explicitly or `ports=false`
to require the C++ pass.

## Build a pipeline

[`JuliaIR.register!`](@ref) uses the pass builder's library. If you use a port's
`jl-` name on Julia's LLVM, register the ports explicitly.

```@example passes
Context(; opaque_pointers=true) do ctx
    @dispose mod=parse(LLVM.Module, ir) pb=PassBuilder() begin
        JuliaIR.register!(pb; ports=true)
        add!(pb, "jl-remove-ni")
        run!(pb, mod)
        string(mod.datalayout)
    end
end
```

For automatic selection, use `JuliaIR.register!(pb)` and
`add!(pb, JuliaIR.RemoveNIPass())`. See [`JuliaIR.Pass`](@ref) for pass options.
[`JuliaIR.optimize!(mod; level=2)`](@ref JuliaIR.optimize!) runs
[Julia's full pipeline](pipeline.md). The [`jlopt` driver](testing.md#jlopt) runs
the ports from the command line.

## Switch LLVM libraries

Register a library once. Create the module, pass builder and passes inside the
context of the library that will run them.

```julia
lib = LLVM.register_library!(:other, "/path/to/libLLVM-standalone.so")
Context(; library=lib, opaque_pointers=true) do ctx
    @dispose mod=parse(LLVM.Module, ir) begin
        run!(JuliaIR.RemoveNIPass(), mod)
        string(mod.datalayout)
    end
end
```

For an existing context, `context!(ctx) do ... end` selects both the context and its
library. Transfer IR between libraries as bitcode. Check the [data layout](type_lowering.md)
after parsing, since the reader can upgrade it and the two libraries can disagree on
implicit alignments.

## Compatibility

- The running Julia selects the IR dialect ([`JuliaIR.Dialect`](@ref)). Use the
  Julia version that generated the IR. JuliaIR supports Julia 1.10 through 1.15
  with the stock GC and requires LLVM.jl 10.11 or later.
- The active library determines LLVM API and intrinsic versions. [CI](testing.md)
  tests the ports with Julia's bundled LLVM and standalone LLVM 23.
- The ports require opaque pointers. Parse typed-pointer IR from older Julia versions
  in a context created with `opaque_pointers=true` to upgrade it.
- Passes that need [runtime facts](runtime.md) such as task field offsets read them
  from the running Julia unless you supply overrides. GPU code without runtime
  operations needs no such information.

## Passes

Required passes run even on `optnone` functions. Version-specific ports do
nothing outside the ranges shown. The table lists Julia's
names alongside the names accepted by [`JuliaIR.register!`](@ref).

| Pass | Julia's name | Required |
|------|--------------|----------|
| `jl-remove-ni` | `RemoveNI` | yes |
| `jl-alloc-opt` | `AllocOpt` | no |
| `jl-propagate-addrspaces` | `PropagateJuliaAddrspaces` | yes |
| `jl-demote-float16` | `DemoteFloat16` | yes |
| `jl-gc-invariant-verifier` | `GCInvariantVerifier` | yes |
| `jl-combine-muladd` | `CombineMulAdd` (Julia 1.10 and 1.11) | no |
| `jl-late-lower-gc-frame` | `LateLowerGCFrame` | yes |
| `jl-final-lower-gc` | `FinalLowerGC` (a module pass on Julia 1.10, a function pass later, see [FinalLowerGC](final_lower_gc.md)) | yes |
| `jl-late-gc-cleanup` | (`LateLowerGCFrame` on functions without a GC frame, for GPUs) | yes |
| `jl-lower-exc-handlers` | `LowerExcHandlers` (Julia 1.10 to 1.12) | yes |
| `jl-lower-simdloop` | `LowerSIMDLoop` (a loop pass) | no |
| `jl-licm` | `JuliaLICM` (a loop pass, see [JuliaLICM](julia_licm.md)) | no |
| `jl-lower-ptls` | `LowerPTLSPass` (a module pass, see [LowerPTLS](lower_ptls.md)) | yes |
| `jl-expand-atomic-modify` | `ExpandAtomicModify` (Julia 1.13 and later) | no |
| `jl-cancellation-lowering` | `CancellationLowering` (Julia 1.15 and later) | yes |
| `jl-remove-addrspaces` | `RemoveJuliaAddrspaces` | yes |
| `jl-remove-all-addrspaces` | `RemoveAddrspaces` | yes |
| `jl-cpu-features` | `CPUFeatures` | yes |
| `jl-multiversioning` | `JuliaMultiVersioning` (a module pass, see [JuliaMultiVersioning](multiversioning.md)) | yes |

## Differences from Julia

The ports follow the IR and runtime conventions of the running Julia. They also
apply fixes from newer Julia versions wherever the same rules hold.

### AllocOpt

- Stack slots stay live across overlapping GC preserves. The C++ walk can stop at an
  already visited block and end a lifetime while a raw pointer is still live.
- On targets such as AMDGPU, stack pointers may be narrower than generic pointers.
  AllocOpt casts the data pointer of a stack-allocated `Memory` to the generic type
  its header stores. It casts derived pointers at `julia.pointer_from_objref`, where
  the field address is available.
- Reference slots use the size and ABI alignment of address space 10 in the module's
  data layout. The `Memory` header and GC pool limit also use the target layout,
  including in LateLowerGCFrame and CancellationLowering.
- The port handles zero-sized fields and keeps `memset` writes that start in a gap
  before a retained field (JuliaLang/julia#66184). It clears whole stack allocations with references unless
  marked uninitialized. This matters since Julia 1.13.4 stopped emitting some null
  stores (JuliaLang/julia#60924, #65612).
- The escape analysis includes Julia 1.13's fixes for disjoint fields, references,
  `cmpxchg` and `atomicrmw` (JuliaLang/julia#62166, #61131, #62752). Split slots
  use non-atomic operations. The port also handles `julia.gc_loaded`, write barriers
  with multiple children and unreachable allocations (#63998).
- Stack storage uses aligned integer chunks and at least 16-byte alignment for SROA
  (#60699). A `memset` initializes the storage unless the allocation explicitly
  permits uninitialized data (#52169, #55879).

### Address spaces and verification

- PropagateJuliaAddrspaces lifts pointers into the common address space of their
  leaves and skips uses of constant data. It overloads `llvm.memset` on the length
  type and preserves `llvm.memset.inline`.
- RemoveNI removes the first `ni:` component even at the start of the layout.
- GCInvariantVerifier checks vectors of pointers on every version (#54113), allows
  loads of derived pointers from constant memory (JuliaLang/julia#65389) and
  reports violations together in a [`JuliaIR.GCInvariantError`](@ref).
  `jlopt` prints the error and aborts like `opt`.

### Arithmetic and loops

- DemoteFloat16 leaves `fneg` at its original precision. Widening a signaling NaN
  can set its quiet bit, whereas negation must change only the sign. The port also
  preserves names and accepts explicit `fp16`, `bf16` and `jit_features` policies.
- LowerSIMDLoop marks the multiply feeding a reduction for contraction on all Julia
  versions (#55802). It creates distinct loop IDs to avoid changing unrelated
  metadata, tolerates null operands and attaches remarks to the header terminator.
- ExpandAtomicModify emits an exchange after computing its new value, follows the
  call across blocks split by inlining and uses at least monotonic ordering for
  `atomicrmw`. It raises [`JuliaIR.AtomicModifyError`](@ref) for unsupported types,
  orderings and operations. LLVM skips this pass on `optnone` functions, so their
  `julia.atomicmodify` calls can remain.

### Runtime and target passes

LowerExcHandlers declares runtime functions only when it lowers a handler.
It raises [`JuliaIR.HandlerNestingError`](@ref) for unmatched exits and nonconstant
exit counts. Lifetime markers omit the size argument on LLVM 22 and later.

The following pages describe the other differences and their effects on generated IR.

- [LateLowerGCFrame](late_lower_gc_frame.md), [FinalLowerGC](final_lower_gc.md),
  [LowerPTLS](lower_ptls.md) and [CancellationLowering](cancellation_lowering.md)
- [RemoveJuliaAddrspaces](remove_addrspaces.md) and [JuliaLICM](julia_licm.md)
- [CPUFeatures](cpu_features.md) and [JuliaMultiVersioning](multiversioning.md)
