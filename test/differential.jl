module DifferentialHarnessTests
using Test
include("differential/run.jl")

@testset "differential normalization" begin
    function frame(; aligned=false, second=4)
        split("""
            define void @f() {
              %0 = call $(aligned ? "align 32 " : "")ptr @julia.new_gc_frame(i32 8)
              %1 = call ptr @julia.get_gc_frame_slot(ptr %0, i32 0)
              %2 = call ptr @julia.get_gc_frame_slot(ptr %0, i32 $second)
              store [4 x ptr] zeroinitializer, ptr %1
              store ptr null, ptr %2
              ret void
            }
            """, '\n')
    end
    function swapped(lines, second)
        out = copy(lines)
        out[3] = replace(out[3], "i32 0" => "i32 $second")
        out[4] = replace(out[4], "i32 $second" => "i32 0")
        out
    end

    # Equal-sized slots may exchange places if their uses follow the exchange.
    original = frame()
    @test canonical_frame_slots(original) == canonical_frame_slots(swapped(original, 4))

    # Moving a four-pointer store to slot 6 overflows an eight-pointer frame.
    # Comparing just the set of indices would miss this, even with extra alignment.
    for aligned in (false, true)
        original = frame(; aligned, second=6)
        @test canonical_frame_slots(original) != canonical_frame_slots(swapped(original, 6))
    end
    aligned = frame(; aligned=true)
    @test canonical_frame_slots(aligned) == aligned

    # The upstream padding fixture has equal-sized buffers at slots 6 and 14.
    padding = split("""
        define void @overaligned_gc_padding(<4 x ptr addrspace(10)> %0) {
          %2 = call align 64 ptr @julia.new_gc_frame(i32 18)
          %3 = call ptr @julia.get_gc_frame_slot(ptr %2, i32 14)
          %4 = call ptr @julia.get_gc_frame_slot(ptr %2, i32 6)
          %5 = call ptr @julia.get_pgcstack()
          call void @julia.push_gc_frame(ptr %2, i32 18)
          store <4 x ptr addrspace(10)> %0, ptr %3, align 64
          store <4 x ptr addrspace(10)> %0, ptr %4, align 64
          call void @aligned_short_root_array(ptr nonnull align 64 %3)
          call void @aligned_short_root_array(ptr nonnull align 64 %4)
          call void @julia.pop_gc_frame(ptr %2)
          ret void
        }""", '\n')
    exchanged = copy(padding)
    exchanged[7:10] = replace.(exchanged[7:10], "%3" => "%4", "%4" => "%3")
    @test padding != exchanged
    @test canonical_padding_fixture(padding) == canonical_padding_fixture(exchanged)
    for (old, new) in ("i32 18" => "i32 17", "i32 14" => "i32 15",
                       "<4 x ptr" => "<8 x ptr", "align 64" => "align 32")
        damaged = replace.(exchanged, old => new)
        @test canonical_padding_fixture(damaged) == damaged
        @test canonical_padding_fixture(damaged) != canonical_padding_fixture(padding)
    end
    extra_use = copy(exchanged)
    insert!(extra_use, 11, "  store ptr null, ptr %3")
    @test canonical_padding_fixture(extra_use) == extra_use
    @test canonical_padding_fixture([exchanged; "! error: unrelated"]) ==
          [canonical_padding_fixture(padding); "! error: unrelated"]

    original = ["!named = !{!2}", "!2 = !{!3, !\"literal !3\"}", "!3 = !{i32 1}"]
    renumbered = ["!named = !{!9}", "!8 = !{i32 1}", "!9 = !{!8, !\"literal !3\"}"]
    @test canonical_metadata_numbers(original) == canonical_metadata_numbers(renumbered)
    changed_string = replace.(renumbered, "literal !3" => "literal !8")
    @test canonical_metadata_numbers(original) != canonical_metadata_numbers(changed_string)
end

@testset "GC frame push order" begin
    load_first = [
        "define void @f(ptr %0, ptr %1) {",
        "  %2 = load ptr, ptr %0, align 8",
        "  %3 = getelementptr inbounds ptr, ptr %1, i32 1",
        "  store ptr %2, ptr %3, align 8, !tbaa !0",
        "  ret void", "}",
    ]
    gep_first = [load_first[1],
        "  %2 = getelementptr inbounds ptr, ptr %1, i32 1",
        "  %3 = load ptr, ptr %0, align 8",
        "  store ptr %3, ptr %2, align 8, !tbaa !0",
        load_first[5:end]...,
    ]
    @test canonical_frame_push(load_first) == load_first
    @test canonical_frame_push(gep_first) == load_first
    dependent = copy(gep_first)
    dependent[3] = replace(dependent[3], "ptr %0" => "ptr %2")
    @test canonical_frame_push(dependent) == dependent
    extra_use = copy(gep_first)
    insert!(extra_use, 5, "  call void @use(ptr %2)")
    @test canonical_frame_push(extra_use) == extra_use
    wrong_store = copy(gep_first)
    wrong_store[4] = "  store ptr %2, ptr %3, align 8, !tbaa !0"
    @test canonical_frame_push(wrong_store) == wrong_store
    changed_align = replace.(gep_first, "align 8" => "align 4")
    @test canonical_frame_push(changed_align) != load_first
    changed_metadata = replace.(gep_first, "!tbaa !0" => "!tbaa !1")
    @test canonical_frame_push(changed_metadata) != load_first
    volatile = replace.(gep_first, "load ptr" => "load volatile ptr")
    @test canonical_frame_push(volatile) != load_first
    @test canonical_frame_push(volatile)[2] == "  %2 = load volatile ptr, ptr %0, align 8"
end

@testset "frame slot byte offsets" begin
    f = ["define void @f() {",
         "  %1 = alloca ptr, i32 5, align 16, !dbg !2",
         "  %2 = alloca ptr, i32 5, align 8",
         "  %3 = getelementptr inbounds ptr, ptr %1, i32 0",
         "  %4 = getelementptr inbounds ptr, ptr %1, i32 2, !dbg !3",
         "  %5 = getelementptr inbounds ptr, ptr %1, i32 4",
         "  %6 = getelementptr inbounds ptr, ptr %1, i32 5",
         "  %7 = getelementptr inbounds ptr, ptr %2, i32 3",
         "  %8 = getelementptr inbounds ptr, ptr %1, i32 %0",
         "}"]
    out = frame_slot_byte_offsets(f)
    @test out[5] == "  %4 = getelementptr inbounds nuw i8, ptr %1, i64 16, !dbg !3"
    @test out[6] == "  %5 = getelementptr inbounds nuw i8, ptr %1, i64 32"
    # the header, outside the frame, another alloca, a dynamic index
    @test out[[1:4; 7:end]] == f[[1:4; 7:end]]
    # with 32-bit pointers, and with 32-bit indices of 64-bit pointers
    out32 = frame_slot_byte_offsets(["target datalayout = \"e-m:e-p:32:32-i64:64\""; f])
    @test out32[6] == "  %4 = getelementptr inbounds nuw i8, ptr %1, i32 8, !dbg !3"
    narrow = frame_slot_byte_offsets(["target datalayout = \"e-p:64:64:64:32\""; f])
    @test narrow[6] == "  %4 = getelementptr inbounds nuw i8, ptr %1, i32 16, !dbg !3"
    # pointers that are allocated larger than they are
    padded = frame_slot_byte_offsets(["target datalayout = \"e-p:32:64\""; f])
    @test padded[6] == "  %4 = getelementptr inbounds nuw i8, ptr %1, i32 16, !dbg !3"
    # an array of pointers that isn't an array alloca
    buffer = ["define void @f() {", "  %1 = alloca [4 x ptr], align 16",
              "  %2 = getelementptr inbounds ptr, ptr %1, i32 2", "}"]
    @test frame_slot_byte_offsets(buffer) == buffer
    # a frame of another function
    @test frame_slot_byte_offsets([f[1:2]; "}"; "define void @g() {"; f[5]; "}"])[5] == f[5]
end

@testset "accepted outputs verify" begin
    e = Recorded("P", "*", r".*", String[], "", "port", r"^  store ptr null", :accept, "", "", "")
    port = "define void @f() {\n  store ptr null, ptr @g, align 8\n  ret void\n}"
    cpp = "define void @f() {\n  ret void\n}"
    @test explain(cpp, port, [e])[1] === :accepted
    @test explain(cpp, port * "\n! invalid IR: bad", [e])[1] === :different
    @test explain(cpp * "\n! invalid IR: bad", port, [e])[1] === :different
    status = Recorded("P", "*", r".*", String[], "", "port", r"^! invalid IR: bad", :accept, "", "", "")
    @test explain(cpp, port * "\n! invalid IR: bad", [status])[1] === :accepted
    # a remark isn't a failure: accepting it doesn't accept invalid IR
    remark = Recorded("P", "*", r".*", String[], "", "port", r"^! remark ", :accept, "", "", "")
    @test explain(cpp, port * "\n! invalid IR: bad\n! remark passed P r in f: m", [remark])[1] === :different
end

@testset "overaligned padding fixture in pipelines" begin
    lines = ["define void @before() {", "  call void @f()", "  ret void", "}",
             "define void @overaligned_gc_padding(<4 x ptr> %0) {", "  %2 = alloca ptr, i32 20, align 64",
             "  ret void", "}",
             "define void @after() {", "  ret void", "}"]
    @test without_padding_fixture(lines) == [lines[1:4]; lines[9:11]]
    # the rest of the module is compared as it is
    changed = [l == "  call void @f()" ? "  call void @g()" : l for l in lines]
    @test without_padding_fixture(changed) != without_padding_fixture(lines)
    other = filter(!startswith("define void @overaligned"), lines)
    @test without_padding_fixture(other) == other
end

@testset "exception order" begin
    # canonicalizations see the lines as the other exceptions rewrote them, whatever the
    # order of the exceptions
    CANONICALIZATIONS["test"] = lines -> [l == "b" ? "c" : l for l in lines]
    canonicalize = Recorded("p", "*", r".*", String[], "", "both", r"", :canonicalize,
                            "test", "", "")
    rewrite = Recorded("p", "*", r".*", String[], "", "both", r"^a$", :replace, "b", "", "")
    for exceptions in ([canonicalize, rewrite], [rewrite, canonicalize])
        lines, used = rewritten("a", "cpp", exceptions)
        @test lines == ["c"]
        @test sort(used) == [1, 2]
    end
    delete!(CANONICALIZATIONS, "test")
end

@testset "GPU cleanup preparation" begin
    @dispose ctx=Context(; opaque_pointers=true) mod=parse(LLVM.Module, """
        declare void @julia.safepoint(ptr)
        declare void @device_call(ptr)
        define void @kernel(ptr %page) {
            call void @julia.safepoint(ptr %page)
            call void @device_call(ptr %page)
            call void @julia.safepoint(ptr %page)
            ret void
        }
        """) begin
        gpu_like!(mod)
        @test isempty(mod.functions["julia.safepoint"].uses)
        @test length(collect(mod.functions["device_call"].uses)) == 1
        @test isempty(JuliaIR.unsupported_constructs(mod.functions["kernel"],
                                                    JuliaIR.Dialect(VERSION)))
        run!(JuliaIR.LateGCCleanupPass(; ports=true), mod)
        @test length(collect(mod.functions["device_call"].uses)) == 1
        @test LLVM.verify(mod) === nothing
    end
end

end
