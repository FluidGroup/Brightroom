import Foundation
import PackagePlugin

/// SwiftPM's legacy macOS command-line build leaves Metal files unhandled.
/// Compile them into the same default library that Xcode and Swift Build
/// generate automatically. A declared output also provides Bundle.module.
@main
struct BuildMaskKernels: BuildToolPlugin {

  func createBuildCommands(context: PluginContext, target: any Target) async throws -> [Command] {
    guard let module = target.sourceModule else { return [] }
    let shaders = module.sourceFiles
      .filter { $0.type == .unknown && $0.url.pathExtension == "metal" }
      .map(\.url)
    guard !shaders.isEmpty else { return [] }

    let header = target.directoryURL.appending(path: "BrushStampFalloff.metalh")
    let output = context.pluginWorkDirectoryURL.appending(path: "default.metallib")
    return [
      .buildCommand(
        displayName: "Compile Brightroom mask shaders (macOS)",
        executable: URL(fileURLWithPath: "/usr/bin/xcrun"),
        arguments: ["--sdk", "macosx", "metal", "-target", "air64-apple-macos14.0"]
          + shaders.map(\.path) + ["-o", output.path],
        inputFiles: shaders + [header],
        outputFiles: [output]
      )
    ]
  }
}
