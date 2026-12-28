; Derived pointers loaded from constant memory, e.g. from the lookup table that SimplifyCFG
; makes of a switch over constants, are permanently rooted (JuliaLang/julia#65389).
; RUN: opt -passes='function(jl-late-lower-gc-frame)' -S %s | FileCheck %s

@a = private constant i64 1
@b = private constant i64 2
@table = private constant [2 x ptr addrspace(11)] [ptr addrspace(11) addrspacecast (ptr @a to ptr addrspace(11)), ptr addrspace(11) addrspacecast (ptr @b to ptr addrspace(11))]

declare ptr @julia.get_pgcstack()
declare void @safepoint()
declare void @use(ptr addrspace(11))

; CHECK-LABEL: @from_table(
; CHECK-NOT: %gcframe
; CHECK: call void @use(ptr addrspace(11) %p)
define void @from_table(i64 %i) {
  %pgcstack = call ptr @julia.get_pgcstack()
  %slot = getelementptr inbounds [2 x ptr addrspace(11)], ptr @table, i64 0, i64 %i
  %p = load ptr addrspace(11), ptr %slot
  call void @safepoint()
  call void @use(ptr addrspace(11) %p)
  ret void
}

; CHECK-LABEL: @from_const(
; CHECK-NOT: %gcframe
; CHECK: call void @use(ptr addrspace(11) %merged)
define void @from_const(ptr %q, i1 %c) {
top:
  %pgcstack = call ptr @julia.get_pgcstack()
  br i1 %c, label %lookup, label %join
lookup:
  %p = load ptr addrspace(11), ptr %q, !tbaa !0
  br label %join
join:
  %merged = phi ptr addrspace(11) [ %p, %lookup ], [ addrspacecast (ptr @a to ptr addrspace(11)), %top ]
  call void @safepoint()
  call void @use(ptr addrspace(11) %merged)
  ret void
}

!0 = !{!1, !1, i64 0, i64 1}
!1 = !{!"jtbaa_const", !2}
!2 = !{!"jtbaa"}
