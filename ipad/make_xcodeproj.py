#!/usr/bin/env python3
"""生成 iPad 端「Lumora 手稿同步」的 Xcode 工程（无需 XcodeGen）。

iPad 端只依赖 UIKit/SwiftUI/PencilKit/MultipeerConnectivity 与
LumoraCore 里两个平台无关的源文件（InkSyncProtocol.swift / Models.swift），
所以直接把源文件编进 App target，避免跨 SDK 链接。
"""

import hashlib
import os
import plistlib
import shutil

HERE = os.path.dirname(os.path.abspath(__file__))
PROJECT_NAME = "LumoraInkCompanion"
TARGET_NAME = "LumoraInkCompanion"
BUNDLE_ID = "com.lumora.ink-companion"

import pathlib

SOURCES = [
    f"ipad/{PROJECT_NAME}/LumoraInkCompanionApp.swift",
    f"ipad/{PROJECT_NAME}/PencilCanvas.swift",
    f"ipad/{PROJECT_NAME}/CompanionConnection.swift",
    "../macos/Sources/LumoraCore/InkSyncProtocol.swift",
    "../macos/Sources/LumoraCore/InkModel.swift",
]

FRAMEWORKS = [
    "UIKit.framework",
    "SwiftUI.framework",
    "PencilKit.framework",
    "MultipeerConnectivity.framework",
    "Foundation.framework",
    "CoreGraphics.framework",
]

ROOT = os.path.dirname(HERE)


def _quote(value: str) -> str:
    """OpenStep plist 的字符串写法：只在必要时加引号。"""
    safe = set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_$./")
    if value and all(ch in safe for ch in value):
        return value
    escaped = value.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n")
    return f'"{escaped}"'


def openstep_dump(value, indent: int = 0) -> str:
    """把嵌套 dict/list/标量写成 Xcode 认识的 OpenStep plist。

    Xcode 的 project.pbxproj 不接受 XML plist（会静默打不开工程），
    所以这里自己序列化。
    """
    pad = "\t" * indent
    inner = "\t" * (indent + 1)
    if isinstance(value, dict):
        if not value:
            return "{\n" + pad + "}"
        lines = ["{"]
        for key in value:
            lines.append(f"{inner}{_quote(str(key))} = {openstep_dump(value[key], indent + 1)};")
        lines.append(pad + "}")
        return "\n".join(lines)
    if isinstance(value, list):
        if not value:
            return "(\n" + pad + ")"
        lines = ["("]
        for item in value:
            lines.append(f"{inner}{openstep_dump(item, indent + 1)},")
        lines.append(pad + ")")
        return "\n".join(lines)
    if isinstance(value, bool):
        return "1" if value else "0"
    if isinstance(value, (int, float)):
        return str(value)
    return _quote(str(value))


def oid(*parts: str) -> str:
    """稳定的 24 位十六进制对象 ID。"""
    digest = hashlib.sha1("/".join(parts).encode()).hexdigest()
    return digest[:24].upper()


def main() -> None:
    proj_dir = os.path.join(HERE, f"{PROJECT_NAME}.xcodeproj")
    if os.path.isdir(proj_dir):
        shutil.rmtree(proj_dir)
    os.makedirs(proj_dir)

    objects = {}

    def add(key: str, value: dict) -> str:
        objects[key] = value
        return key

    # ---- 文件引用 ----
    root_group = oid("group", "root")
    app_group = oid("group", "app")
    core_group = oid("group", "core")
    products_group = oid("group", "products")
    frameworks_group = oid("group", "frameworks")

    file_refs = {}
    build_files = []
    group_children = {app_group: [], core_group: []}

    for path in SOURCES:
        name = os.path.basename(path)
        ref = oid("ref", path)
        add(ref, {
            "isa": "PBXFileReference",
            "lastKnownFileType": "sourcecode.swift",
            "name": name,
            "path": os.path.relpath(os.path.join(ROOT, path), HERE),
            "sourceTree": "<group>",
        })
        file_refs[path] = ref
        bf = oid("build", path)
        add(bf, {"isa": "PBXBuildFile", "fileRef": ref})
        build_files.append(bf)
        group = app_group if path.startswith("ipad/") else core_group
        group_children[group].append(ref)

    info_ref = oid("ref", "Info.plist")
    add(info_ref, {
        "isa": "PBXFileReference",
        "lastKnownFileType": "text.plist.xml",
        "path": "Info.plist",
        "sourceTree": "<group>",
    })
    group_children[app_group].append(info_ref)

    entitlements_ref = oid("ref", "entitlements")
    add(entitlements_ref, {
        "isa": "PBXFileReference",
        "lastKnownFileType": "text.plist.entitlements",
        "path": f"{TARGET_NAME}.entitlements",
        "sourceTree": "<group>",
    })
    group_children[app_group].append(entitlements_ref)

    framework_refs = {}
    framework_children = []
    framework_build_files = []
    for fw in FRAMEWORKS:
        ref = oid("ref", "fw", fw)
        add(ref, {
            "isa": "PBXFileReference",
            "lastKnownFileType": "wrapper.framework",
            "name": fw,
            "path": f"System/Library/Frameworks/{fw}",
            "sourceTree": "SDKROOT",
        })
        framework_refs[fw] = ref
        framework_children.append(ref)
        bf = oid("build", "fw", fw)
        add(bf, {"isa": "PBXBuildFile", "fileRef": ref})
        framework_build_files.append(bf)

    product_ref = oid("ref", "product")
    add(product_ref, {
        "isa": "PBXFileReference",
        "explicitFileType": "wrapper.application",
        "includeInIndex": 0,
        "path": f"{PRODUCT_NAME}.app",
        "sourceTree": "BUILT_PRODUCTS_DIR",
    })

    add(products_group, {
        "isa": "PBXGroup",
        "children": [product_ref],
        "name": "Products",
        "sourceTree": "<group>",
    })
    add(frameworks_group, {
        "isa": "PBXGroup",
        "children": framework_children,
        "name": "Frameworks",
        "sourceTree": "<group>",
    })
    add(app_group, {
        "isa": "PBXGroup",
        "children": group_children[app_group],
        "name": TARGET_NAME,
        "sourceTree": "<group>",
    })
    add(core_group, {
        "isa": "PBXGroup",
        "children": group_children[core_group],
        "name": "LumoraCore (共享)",
        "sourceTree": "<group>",
    })
    add(root_group, {
        "isa": "PBXGroup",
        "children": [app_group, core_group, frameworks_group, products_group],
        "sourceTree": "<group>",
    })

    # ---- 构建阶段 ----
    sources_phase = oid("phase", "sources")
    add(sources_phase, {
        "isa": "PBXSourcesBuildPhase",
        "buildActionMask": 2147483647,
        "files": build_files,
        "runOnlyForDeploymentPostprocessing": 0,
    })
    frameworks_phase = oid("phase", "frameworks")
    add(frameworks_phase, {
        "isa": "PBXFrameworksBuildPhase",
        "buildActionMask": 2147483647,
        "files": framework_build_files,
        "runOnlyForDeploymentPostprocessing": 0,
    })
    resources_phase = oid("phase", "resources")
    add(resources_phase, {
        "isa": "PBXResourcesBuildPhase",
        "buildActionMask": 2147483647,
        "files": [],
        "runOnlyForDeploymentPostprocessing": 0,
    })

    # ---- 构建配置 ----
    common = {
        "ALWAYS_SEARCH_USER_PATHS": "NO",
        "CLANG_ENABLE_MODULES": "YES",
        "CODE_SIGN_STYLE": "Automatic",
        "CODE_SIGN_ENTITLEMENTS": f"{TARGET_NAME}.entitlements",
        "CURRENT_PROJECT_VERSION": "1",
        "ENABLE_USER_SCRIPT_SANDBOXING": "YES",
        "GENERATE_INFOPLIST_FILE": "NO",
        "INFOPLIST_FILE": "Info.plist",
        "IPHONEOS_DEPLOYMENT_TARGET": "17.0",
        "MARKETING_VERSION": "1.0.0",
        "PRODUCT_BUNDLE_IDENTIFIER": BUNDLE_ID,
        "PRODUCT_NAME": "$(TARGET_NAME)",
        "SDKROOT": "iphoneos",
        "SUPPORTED_PLATFORMS": "iphoneos iphonesimulator",
        "SWIFT_EMIT_LOC_STRINGS": "NO",
        "SWIFT_VERSION": "5.9",
        "TARGETED_DEVICE_FAMILY": "1,2",
    }
    project_debug = dict(common, **{
        "DEBUG_INFORMATION_FORMAT": "dwarf",
        "ENABLE_TESTABILITY": "YES",
        "ONLY_ACTIVE_ARCH": "YES",
        "SWIFT_ACTIVE_COMPILATION_CONDITIONS": "DEBUG",
        "SWIFT_OPTIMIZATION_LEVEL": "-Onone",
    })
    project_release = dict(common, **{
        "DEBUG_INFORMATION_FORMAT": "dwarf-with-dsym",
        "SWIFT_COMPILATION_MODE": "wholemodule",
        "SWIFT_OPTIMIZATION_LEVEL": "-O",
        "VALIDATE_PRODUCT": "YES",
    })

    target_debug = oid("config", "target", "debug")
    add(target_debug, {
        "isa": "XCBuildConfiguration",
        "buildSettings": {
            "CODE_SIGN_STYLE": "Automatic",
            "PRODUCT_BUNDLE_IDENTIFIER": BUNDLE_ID,
            "INFOPLIST_FILE": "Info.plist",
            "SWIFT_OPTIMIZATION_LEVEL": "-Onone",
        },
        "name": "Debug",
    })
    target_release = oid("config", "target", "release")
    add(target_release, {
        "isa": "XCBuildConfiguration",
        "buildSettings": {
            "CODE_SIGN_STYLE": "Automatic",
            "PRODUCT_BUNDLE_IDENTIFIER": BUNDLE_ID,
            "INFOPLIST_FILE": "Info.plist",
        },
        "name": "Release",
    })
    project_debug_id = oid("config", "project", "debug")
    add(project_debug_id, {"isa": "XCBuildConfiguration",
                           "buildSettings": project_debug, "name": "Debug"})
    project_release_id = oid("config", "project", "release")
    add(project_release_id, {"isa": "XCBuildConfiguration",
                             "buildSettings": project_release, "name": "Release"})

    target_config_list = oid("configlist", "target")
    add(target_config_list, {
        "isa": "XCConfigurationList",
        "buildConfigurations": [target_debug, target_release],
        "defaultConfigurationIsVisible": 0,
        "defaultConfigurationName": "Release",
    })
    project_config_list = oid("configlist", "project")
    add(project_config_list, {
        "isa": "XCConfigurationList",
        "buildConfigurations": [project_debug_id, project_release_id],
        "defaultConfigurationIsVisible": 0,
        "defaultConfigurationName": "Release",
    })

    # ---- Target / Project ----
    native_target = oid("target", TARGET_NAME)
    add(native_target, {
        "isa": "PBXNativeTarget",
        "buildConfigurationList": target_config_list,
        "buildPhases": [sources_phase, frameworks_phase, resources_phase],
        "buildRules": [],
        "dependencies": [],
        "name": TARGET_NAME,
        "productName": TARGET_NAME,
        "productReference": product_ref,
        "productType": "com.apple.product-type.application",
    })

    add(oid("project"), {
        "isa": "PBXProject",
        "attributes": {
            "BuildIndependentTargetsInParallel": 1,
            "LastSwiftUpdateCheck": "1500",
            "LastUpgradeCheck": "1500",
            "TargetAttributes": {
                native_target: {"CreatedOnToolsVersion": "15.0"},
            },
        },
        "buildConfigurationList": project_config_list,
        "compatibilityVersion": "Xcode 14.0",
        "developmentRegion": "zh-Hans",
        "hasScannedForEncodings": 0,
        "knownRegions": ["zh-Hans", "Base"],
        "mainGroup": root_group,
        "productRefGroup": products_group,
        "projectDirPath": "",
        "projectRoot": "",
        "targets": [native_target],
    })

    pbxproj = {
        "archiveVersion": "1",
        "classes": {},
        "objectVersion": "56",
        "objects": objects,
        "rootObject": oid("project"),
    }
    with open(os.path.join(proj_dir, "project.pbxproj"), "w", encoding="utf-8") as handle:
        handle.write("// !$*UTF8*$!\n")
        handle.write(openstep_dump(pbxproj) + "\n")

    # ---- 共享 Scheme（xcodebuild -scheme 需要；Xcode 的 scheme 是元素式 XML，
    #      不是 plist，所以这里手写）----
    schemes_dir = os.path.join(proj_dir, "xcshareddata", "xcschemes")
    os.makedirs(schemes_dir)
    ref = (
        '            <BuildableReference\n'
        '               BuildableIdentifier = "primary"\n'
        f'               BlueprintIdentifier = "{native_target}"\n'
        f'               BuildableName = "{PRODUCT_NAME}.app"\n'
        f'               BlueprintName = "{TARGET_NAME}"\n'
        f'               ReferencedContainer = "container:{PROJECT_NAME}.xcodeproj">\n'
        '            </BuildableReference>\n'
    )
    runnable_ref = ref.replace("            <BuildableReference", "         <BuildableReference") \
                      .replace("            </BuildableReference>", "         </BuildableReference>")
    scheme = f'''<?xml version="1.0" encoding="UTF-8"?>
<Scheme
   LastUpgradeVersion = "1500"
   version = "1.7">
   <BuildAction
      parallelizeBuildables = "YES"
      buildImplicitDependencies = "YES">
      <BuildActionEntries>
         <BuildActionEntry
            buildForTesting = "YES"
            buildForRunning = "YES"
            buildForProfiling = "YES"
            buildForArchiving = "YES"
            buildForAnalyzing = "YES">
{ref}         </BuildActionEntry>
      </BuildActionEntries>
   </BuildAction>
   <TestAction
      buildConfiguration = "Debug"
      selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB"
      selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB"
      shouldUseLaunchSchemeArgsEnv = "YES">
      <Testables>
      </Testables>
   </TestAction>
   <LaunchAction
      buildConfiguration = "Debug"
      selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB"
      selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB"
      launchStyle = "0"
      useCustomWorkingDirectory = "NO"
      ignoresPersistentStateOnLaunch = "NO"
      debugDocumentVersioning = "YES"
      debugServiceExtension = "internal"
      allowLocationSimulation = "YES">
      <BuildableProductRunnable
         runnableDebuggingMode = "0">
{runnable_ref}      </BuildableProductRunnable>
   </LaunchAction>
   <ProfileAction
      buildConfiguration = "Release"
      shouldUseLaunchSchemeArgsEnv = "YES"
      savedToolIdentifier = ""
      useCustomWorkingDirectory = "NO"
      debugDocumentVersioning = "YES">
      <BuildableProductRunnable
         runnableDebuggingMode = "0">
{runnable_ref}      </BuildableProductRunnable>
   </ProfileAction>
   <AnalyzeAction
      buildConfiguration = "Debug">
   </AnalyzeAction>
   <ArchiveAction
      buildConfiguration = "Release"
      revealArchiveInOrganizer = "YES">
   </ArchiveAction>
</Scheme>
'''
    with open(os.path.join(schemes_dir, f"{TARGET_NAME}.xcscheme"), "w", encoding="utf-8") as handle:
        handle.write(scheme)

    print(f"已生成 {proj_dir}")


PRODUCT_NAME = TARGET_NAME

if __name__ == "__main__":
    main()
