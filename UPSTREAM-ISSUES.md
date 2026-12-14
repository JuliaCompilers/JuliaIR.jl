
## AllocOpt ends a lifetime inside a later `gc_preserve_begin` region of the same allocation
- All pins (1.10 through master), `insertLifetime` in `src/llvm-alloc-opt.cpp`: the walk over the dominator tree from
  each `gc_preserve_begin` skips, and doesn't descend from, blocks that the walk from an earlier begin marked. When two
  begins of one allocation start in the same block, a block that only the later preserve covers can get a
  `lifetime.end` inside that preserve's region, so an opaque call that uses the saved pointer could run after it.
  JuliaIR walks each preserve region independently.
- Reproducer: `@two_preserves` in `test/lit/alloc-opt-preserve.ll`.
- Status: not filed.
