const std = @import("std");

/// Each folder under src/ is a module and sees only the modules it is given
/// here, which keeps `intent`, `policy` and `plan` away from the kernel.
pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const host: Tests = .init(b, target, optimize, 1);
    const test_step = b.step("test", "Run the tests that need nothing but this machine");
    test_step.dependOn(&b.addRunArtifact(host.intent).step);
    test_step.dependOn(&b.addRunArtifact(host.netlink).step);
    test_step.dependOn(&b.addRunArtifact(host.machine).step);
    test_step.dependOn(&b.addRunArtifact(host.apply).step);

    const exhaust_step = b.step("exhaust", "Try far more combinations of crashes and failures (slow)");
    const thorough: Tests = .init(b, target, .ReleaseSafe, 2);
    exhaust_step.dependOn(&b.addRunArtifact(thorough.apply).step);

    const lab_step = b.step("lab", "Test against the running kernel, in private namespaces (needs nft)");
    const run_lab = b.addRunArtifact(host.lab);
    run_lab.has_side_effects = true;
    lab_step.dependOn(&run_lab.step);

    const check_step = b.step("check", "Compile for both hardware targets without running");
    for ([_]std.Target.Cpu.Arch{ .x86_64, .aarch64 }) |arch| {
        const hardware: Tests = .init(b, musl(b, arch), optimize, 1);
        check_step.dependOn(&hardware.intent.step);
        check_step.dependOn(&hardware.netlink.step);
        check_step.dependOn(&hardware.machine.step);
        check_step.dependOn(&hardware.apply.step);
        check_step.dependOn(&hardware.lab.step);
    }
}

const Tests = struct {
    intent: *std.Build.Step.Compile,
    netlink: *std.Build.Step.Compile,
    machine: *std.Build.Step.Compile,
    apply: *std.Build.Step.Compile,
    lab: *std.Build.Step.Compile,

    fn init(
        b: *std.Build,
        target: std.Build.ResolvedTarget,
        optimize: std.builtin.Optimize,
        /// How many crashes, and how many failures, to try in one run.
        depth: u8,
    ) Tests {
        const intent = b.createModule(.{
            .root_source_file = b.path("src/intent/intent.zig"),
            .target = target,
            .optimize = optimize,
        });
        intent.addAnonymousImport("two-uplinks.zon", .{
            .root_source_file = b.path("examples/two-uplinks.zon"),
        });

        const netlink = b.createModule(.{
            .root_source_file = b.path("src/netlink/netlink.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "uapi", .module = kernelInterface(b, target, optimize) }},
        });

        const machine = b.createModule(.{
            .root_source_file = b.path("src/machine/machine.zig"),
            .target = target,
            .optimize = optimize,
        });

        const apply = b.createModule(.{
            .root_source_file = b.path("src/apply/apply.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "machine", .module = machine }},
        });
        const options = b.addOptions();
        options.addOption(u8, "depth", depth);
        apply.addOptions("options", options);

        const lab = b.createModule(.{
            .root_source_file = b.path("lab/nft_test.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "netlink", .module = netlink }},
        });

        return .{
            .intent = b.addTest(.{ .name = "intent", .root_module = intent }),
            .netlink = b.addTest(.{ .name = "netlink", .root_module = netlink }),
            .machine = b.addTest(.{ .name = "machine", .root_module = machine }),
            .apply = b.addTest(.{ .name = "apply", .root_module = apply }),
            .lab = b.addTest(.{ .name = "lab", .root_module = lab }),
        };
    }
};

/// Always translated for musl, which selects the kernel headers that ship with
/// Zig over whatever this machine has. The result needs no C library.
fn kernelInterface(
    b: *std.Build,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.Optimize,
) *std.Build.Module {
    const translated = b.addTranslateC(.{
        .root_source_file = b.path("src/netlink/uapi.h"),
        .target = musl(b, target.result.cpu.arch),
        .optimize = optimize,
    });
    return b.createModule(.{
        .root_source_file = translated.getOutput(),
        .target = target,
        .optimize = optimize,
    });
}

fn musl(b: *std.Build, arch: std.Target.Cpu.Arch) std.Build.ResolvedTarget {
    return b.resolveTargetQuery(.{ .cpu_arch = arch, .os_tag = .linux, .abi = .musl });
}
