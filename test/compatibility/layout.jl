# The corpus contains host IR from the running Julia. An omitted i128 alignment
# can mean 8 bytes to Julia's LLVM and 16 to LLVMGPU (llvm/llvm-project#214518).
# Restoring the original layout string alone would then change field offsets.
function explicit_host_layout(layout)
    occursin(r"(^|-)i128:", layout) && return layout
    return layout * "-i128:$(8 * Base.datatype_alignment(Int128))"
end
