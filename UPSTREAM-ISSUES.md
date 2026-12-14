
## AllocOpt ends a lifetime inside a later `gc_preserve_begin` region of the same allocation
- All pins (1.10 through master), `insertLifetime` in `src/llvm-alloc-opt.cpp`: the walk over the dominator tree from
  each `gc_preserve_begin` skips, and doesn't descend from, blocks that the walk from an earlier begin marked. When two
  begins of one allocation start in the same block, a block that only the later preserve covers can get a
  `lifetime.end` inside that preserve's region, so an opaque call that uses the saved pointer could run after it.
  JuliaIR walks each preserve region independently.
- Reproducer: `@two_preserves` in `test/lit/alloc-opt-preserve.ll`.
- Status: not filed.

## Stack pointers in AllocOpt and LateLowerGCFrame

With `A5-p5:32:32` and 64-bit generic pointers, Julia 1.14.0-beta2's C++ passes
produce the following results on the fixtures in `test/lit`.

- `alloc-opt-memory-addrspace.ll` stores a 32-bit stack pointer in the 64-bit
  data field of a `Memory` header. The verifier accepts this store.
- In `alloc-opt-addrspace.ll`, the cast for `@field` precedes its operand. The
  verifier reports a dominance error.
- In `late-lower-gc-frame-addrspace.ll`, replacing the alloca with a generic
  frame slot passes a pointer of the wrong address space to `@use`.

JuliaIR casts the data pointer to the header's type, casts derived pointers at
their uses and restores the original address space for frame slots. Unfiled.

## DemoteFloat16 changes signaling NaNs

On Julia 1.14.0-beta2, set `"julia.hasfp16"="false"` on `@neg_nan` in
`test/lit/demote-float16.ll`. After the C++ pass and InstCombine, the result
has bits `0xfe01`. LLVM's `fneg` only flips the sign bit, so the result should
be `0xfc01`. JuliaIR leaves `fneg` intact. Unfiled.

## RemoveJuliaAddrspaces maps a block before cloning it

On Julia 1.14.0-beta2, the C++ pass crashes in `BlockAddress::get` on
`test/lit/remove-addrspaces-blockaddress.ll`. A global initializer refers to
a block whose function has yet to be cloned. JuliaIR updates those references
after cloning the function. Unfiled.
