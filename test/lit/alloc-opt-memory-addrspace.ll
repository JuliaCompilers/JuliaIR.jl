; A Memory header contains a generic pointer, even when stack pointers are narrower.
; REQUIRES: julia-ge-1.14
; RUN: opt -passes='function(jl-alloc-opt)' -S %s | FileCheck %s

target datalayout = "e-p:64:64-p5:32:32-i64:64-A5-ni:10:11:12:13"

@tag = external addrspace(10) global {}
declare ptr @julia.get_pgcstack()
declare noalias nonnull ptr addrspace(10) @julia.gc_alloc_memory(ptr, i64, ptr addrspace(10), i64, i1)
declare ptr @julia.pointer_from_objref(ptr addrspace(11))
declare token @llvm.julia.gc_preserve_begin(...)
declare void @llvm.julia.gc_preserve_end(token)
declare void @use(ptr)

; CHECK-LABEL: @header(
; CHECK: [[DATA:%.*]] = getelementptr inbounds i8, ptr addrspace(5) %mem, i64 16
; CHECK-NEXT: [[GENERIC:%.*]] = addrspacecast ptr addrspace(5) [[DATA]] to ptr
; CHECK: store ptr [[GENERIC]], ptr addrspace(5)
; CHECK: call void @use(ptr
define void @header() {
  %pgcstack = call ptr @julia.get_pgcstack()
  %mem = call noalias nonnull align 16 ptr addrspace(10) @julia.gc_alloc_memory(ptr %pgcstack, i64 24, ptr addrspace(10) @tag, i64 3, i1 false)
  %d = addrspacecast ptr addrspace(10) %mem to ptr addrspace(11)
  %p = call ptr @julia.pointer_from_objref(ptr addrspace(11) %d)
  %token = call token (...) @llvm.julia.gc_preserve_begin(ptr addrspace(10) %mem)
  call void @use(ptr %p)
  call void @llvm.julia.gc_preserve_end(token %token)
  ret void
}

; CHECK-LABEL: @forward(
; CHECK: [[DATA:%.*]] = getelementptr inbounds i8, ptr addrspace(5) %mem, i64 16
; CHECK-NEXT: [[GENERIC:%.*]] = addrspacecast ptr addrspace(5) [[DATA]] to ptr
; CHECK-NOT: store ptr
; CHECK-NOT: load ptr
; CHECK: load i8, ptr [[GENERIC]]
define i8 @forward() {
  %pgcstack = call ptr @julia.get_pgcstack()
  %mem = call noalias nonnull align 16 ptr addrspace(10) @julia.gc_alloc_memory(ptr %pgcstack, i64 24, ptr addrspace(10) @tag, i64 3, i1 false)
  %field = getelementptr inbounds i8, ptr addrspace(10) %mem, i64 8
  %data = load ptr, ptr addrspace(10) %field
  %value = load i8, ptr %data
  ret i8 %value
}
