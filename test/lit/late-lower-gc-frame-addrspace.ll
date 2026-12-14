; Frame slots use generic pointers. Users of the original alloca still expect
; a pointer in the target's alloca address space.
; RUN: opt -passes='function(jl-late-lower-gc-frame)' -S %s | FileCheck %s

; CHECK-LABEL: @root(
; CHECK: [[SLOT:%.*]] = call ptr @julia.get_gc_frame_slot(
; CHECK-NEXT: [[ROOTS:%.*]] = addrspacecast ptr [[SLOT]] to ptr addrspace(5)
; CHECK: call void @use(ptr addrspace(5) [[ROOTS]])
; CHECK: next:
; CHECK-NEXT: [[LOCAL:%.*]] = call ptr @julia.get_gc_frame_slot(
; CHECK-NEXT: [[COPY:%.*]] = addrspacecast ptr [[LOCAL]] to ptr addrspace(5)
; CHECK: call void @use(ptr addrspace(5) [[COPY]])

target datalayout = "e-p:64:64-p5:32:32-i64:64-n32:64-A5-G1-ni:10:11:12:13"
declare ptr @julia.get_pgcstack()
declare void @jl_safepoint()
declare ptr addrspace(10) @jl_box_int64(i64)
declare void @use(ptr addrspace(5))
define void @root(i64 %x) {
top:
  %pgcstack = call ptr @julia.get_pgcstack()
  %roots = alloca ptr addrspace(10), i32 2, align 8, addrspace(5)
  %v = call ptr addrspace(10) @jl_box_int64(i64 %x)
  call void @jl_safepoint()
  store ptr addrspace(10) %v, ptr addrspace(5) %roots
  call void @use(ptr addrspace(5) %roots)
  br label %next
next:
  call void @use(ptr addrspace(5) %roots)
  ret void
}
