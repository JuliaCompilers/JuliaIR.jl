; Allocas that are moved into the GC frame get their slots in the order in which the pass
; discovers them, scanning each block backwards (JuliaLang/julia#65817).
; RUN: opt -passes='function(jl-late-lower-gc-frame)' -S %s | FileCheck %s

declare ptr @julia.get_pgcstack()
declare ptr addrspace(10) @alloc()
declare void @use(ptr, ptr)

; CHECK-LABEL: @order(
; CHECK-DAG: %a = call ptr @julia.get_gc_frame_slot(ptr %gcframe, i32 2)
; CHECK-DAG: %b = call ptr @julia.get_gc_frame_slot(ptr %gcframe, i32 0)
; CHECK: call void @use(ptr %a, ptr %b)
define void @order() {
  %pgcstack = call ptr @julia.get_pgcstack()
  %a = alloca ptr addrspace(10), i32 2, align 8
  %b = alloca ptr addrspace(10), i32 2, align 8
  %x = call ptr addrspace(10) @alloc()
  store ptr addrspace(10) %x, ptr %a
  store ptr addrspace(10) %x, ptr %b
  call void @use(ptr %a, ptr %b)
  ret void
}
