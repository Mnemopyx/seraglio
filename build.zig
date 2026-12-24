const std = @import("std");

/// Each folder under src/ is a module and sees only the modules it is given
/// here, which keeps `intent`, `policy` and `plan` away from the kernel.
pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const test_step = b.step("test", "Run the tests on this machine");
    test_step.dependOn(&b.addRunArtifact(intentTests(b, target, optimize)).step);

    const check_step = b.step("check", "Compile for both hardware targets without running");
    for ([_]std.Target.Cpu.Arch{ .x86_64, .aarch64 }) |arch| {
        const hardware = b.resolveTargetQuery(.{ .cpu_arch = arch, .os_tag = .linux, .abi = .musl });
        check_step.dependOn(&intentTests(b, hardware, optimize).step);
    }
}

fn intentTests(
    b: *std.Build,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
) *std.Build.Step.Compile {
    const module = b.createModule(.{
        .root_source_file = b.path("src/intent/intent.zig"),
        .target = target,
        .optimize = optimize,
    });
    module.addAnonymousImport("two-uplinks.zon", .{
        .root_source_file = b.path("examples/two-uplinks.zon"),
    });
    return b.addTest(.{ .name = "intent", .root_module = module });
}
