; The second allocation could reuse the first object's address if the comparison
; did not keep it alive (JuliaLang/julia#65412).
; RUN: opt -passes='function(jl-late-lower-gc-frame)' -S %s | FileCheck %s

declare ptr @julia.get_pgcstack()
declare ptr addrspace(10) @alloc()

; CHECK-LABEL: @compare(
; CHECK: [[SLOT:%.*]] = call ptr @julia.get_gc_frame_slot(
; CHECK-NEXT: store ptr addrspace(10) %x, ptr [[SLOT]]
; CHECK-NEXT: %y = call ptr addrspace(10) @alloc()
; CHECK: icmp eq ptr addrspace(10) %x, %y
define i1 @compare() {
  %pgcstack = call ptr @julia.get_pgcstack()
  %x = call ptr addrspace(10) @alloc()
  %y = call ptr addrspace(10) @alloc()
  %same = icmp eq ptr addrspace(10) %x, %y
  ret i1 %same
}
