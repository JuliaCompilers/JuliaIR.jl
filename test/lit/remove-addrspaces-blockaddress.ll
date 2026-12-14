; A global and a function both take the address of a block in a later function.
; RUN: opt -passes=jl-remove-addrspaces -S %s | FileCheck %s

; CHECK: @ip = global ptr blockaddress(@f, %done)
@ip = global ptr blockaddress(@f, %done)

; CHECK-LABEL: define ptr @destination(
; CHECK: ret ptr blockaddress(@f, %done)
define ptr @destination() {
  ret ptr blockaddress(@f, %done)
}

; CHECK-LABEL: define void @f(ptr %x)
; CHECK: indirectbr ptr %dst, [label %done]
define void @f(ptr addrspace(10) %x) {
entry:
  %dst = load ptr, ptr @ip
  indirectbr ptr %dst, [label %done]
done:
  ret void
}
