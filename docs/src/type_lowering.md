# Type lowering

GPUCompiler needs the same LLVM types as Julia's code generator when it builds
kernel arguments. LLVM.jl's `LLVM.Interop` asks Julia to lower the type and rebuilds
the result in the active context, even when it belongs to another LLVM library.

```@example
using LLVM, LLVM.IR, LLVM.Interop

Context(; opaque_pointers=true) do ctx
    pair = convert(LLVMType, Tuple{Int8,Int64})
    box = convert(LLVMType, Vector{Int}; allow_boxed=true)
    (string(pair), string(box))
end
```

Boxed types require `allow_boxed=true`. Use `LLVM.Interop.isboxed(T)` to check
whether Julia boxes `T` and `LLVM.Interop.isghosttype(T)` to check whether it lowers
to `void`. Rebuilding a pointer in a typed-pointer context requires a Julia that
also uses typed pointers (LLVM 16 or older).

JuliaIR adds two sets of queries.

- [`JuliaIR.deserves_argbox`](@ref), [`JuliaIR.deserves_retbox`](@ref),
  [`JuliaIR.deserves_stack`](@ref) and [`JuliaIR.deserves_sret`](@ref) describe
  Julia's calling convention. A struct with a potentially undefined reference
  field can lower to an unboxed type but still pass as a box.
- [`JuliaIR.check_layout`](@ref) compares LLVM's layout with Julia's.

## How Julia lowers types

`check_layout` follows these rules to match the fields of a type with the elements of its
LLVM type. The lowering reads the layout that the running Julia computed for each type
(field offsets and sizes, which fields are references, how inline unions are stored),
never a data layout, so its results describe values of the running Julia. In order:

1. `Union{}` lowers to `void`, and so do the types Julia treats as its aliases (see the
   table below).
2. Types whose values Julia boxes (mutable, abstract and non-concrete types) lower to
   `ptr addrspace(10)`.
3. Types without data (`Nothing`, empty structs, structs of such fields) lower to `void`.
4. Primitive types: `Bool` is `i8`, `Float16`/`BFloat16`/`Float32`/
   `Float64` are `half`/`bfloat`/`float`/`double`, `Core.LLVMPtr{T,AS}` is
   `ptr addrspace(AS)`, and any other primitive is an integer of its size in bits.
5. A `MemoryRef` is a pair of a pointer to the element (an `Int` offset for memory of
   unions or of types without data) and the memory object.
6. Other structs and tuples lower by their fields: a reference field becomes
   `ptr addrspace(10)`, fields without data are dropped, and an inline union field
   (`x::Union{Int32,Nothing}`) becomes integers of the union's alignment covering its
   data, then the byte that selects the member (preceded by an empty array of vectors when
   the union is aligned more than Julia's `MAX_ALIGN`). A `VecElement` becomes its
   element; a tuple of identical `VecElement`s whose primitive element has a power-of-two
   byte size (and, from Julia 1.14 on, as many bits as those bytes hold) becomes an LLVM
   vector (`NTuple{3,VecElement{Float32}}` is `<3 x float>`); fields that all have the
   same LLVM type become an array, everything else a literal struct.

### Differences between Julia versions

The lowering changed between Julia versions. The dialect of the running Julia
([`JuliaIR.Dialect`](@ref)) describes the change that the calling-convention queries
depend on (`boxes_kinds`):

| | 1.10, 1.11 | 1.12, 1.13 | 1.14 and later |
|---|---|---|---|
| `Ptr{T}` | integer (`i64`) | `ptr` | `ptr` |
| aliases of `Union{}` | none | `typeof(Union{})`, `Type{Union{}}` | `typeof(Union{})`, `Type{Union{}}` (a `Core.TypeEq`) |
| kinds (`boxes_kinds`): `DataType`, `Union`, `UnionAll`, `Core.TypeEq`, ... | lowered by their fields (`Union` is `[2 x ptr addrspace(10)]`) | same | boxed |

Other differences follow from what the running Julia has, not from the dialect:
`BFloat16`, `Memory` and `MemoryRef` exist from Julia 1.11 on, and Julia 1.14 has
primitive types of any number of bits (`primitive type P7 7 end` is `i7`).

Julia's `MAX_ALIGN`, the largest alignment Julia gives a primitive type, caps the
integers that represent an inline union (a union with a larger alignment, like one with
a `VecElement` tuple member, gets the alignment marker). It is 8 on x86-64 before Julia
1.12 and 16 from then on (always 16 on AArch64, 4 on 32-bit x86 before 1.12): there,
`struct S; u::Union{Int128,Int8}; end` lowers to `{ i64, i64, i8 }` before 1.12 and
`{ i128, i8 }` after. Julia doesn't expose `MAX_ALIGN`; `check_layout` reads it as the
alignment Julia gives a 256-bit primitive type. That relies on Julia's rule for
primitive types (their size rounded up to a power of two, capped at `MAX_ALIGN`; the
4-byte alignment of 8-byte types on 32-bit x86 doesn't affect a 32-byte type) and on
`MAX_ALIGN` being at most 32 bytes, which holds on every platform and version.

## Moving IR between libraries

Julia addresses fields by byte offset. After reading bitcode, check that the target
still lays out each type as the producer expected. [`JuliaIR.check_layout(T, dl)`](@ref JuliaIR.check_layout)
reports differences in size, array stride, alignment, field offsets and pointer sizes
as [`JuliaIR.LayoutDivergence`](@ref)s.

Restoring the original layout string may be insufficient. For example, consider
this type on x86-64.

```julia
struct Wide
    a::Int8
    b::Int128
end
```

Julia 1.10 places `b` at byte 8 and uses 24 bytes for `Wide`. LLVMGPU can interpret
the same implicit `i128` alignment as 16 bytes, moving `b` to byte 16 and increasing
the size to 32 bytes. When preserving the host ABI, make the source alignment
explicit (`i128:64` here). Julia 1.12 and later use 16-byte alignment on x86-64.

For GPU code use the target ABI. The test fixtures specify `i128:128` for NVPTX and
`i128:64` for the AMDGPU, Metal and SPIR-V examples. AMDGPU also uses 32-bit
pointers in local and private memory (address spaces 3 and 5). A `Core.LLVMPtr`
on a 64-bit host occupies 8 bytes. Padding can hide the difference in a struct's
total size while the pointer field itself still has the wrong width.

## Testing

The package tests check the calling-convention queries against how functions that Julia
compiles receive each argument type of a corpus that covers every lowering rule, and
`check_layout` against the running Julia's data layout and the GPU data layouts above
(pinning the divergences). LLVM.jl tests the lowering itself.
