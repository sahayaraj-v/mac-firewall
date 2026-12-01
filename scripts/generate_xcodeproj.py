#!/usr/bin/env python3
"""
Deterministic generator for MacFirewall.xcodeproj/project.pbxproj and shared xcschemes.
Ensures every Swift source, resource, plist, xcconfig, framework, embed phase, and test file
is wired into a clean, Xcode-15/16-compatible project without requiring external tools.
"""

from __future__ import annotations

import hashlib
import os
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
XCODEPROJ = ROOT / "MacFirewall.xcodeproj"
SCHEMES_DIR = XCODEPROJ / "xcshareddata" / "xcschemes"


def make_id(seed: str) -> str:
    """Returns a deterministic 24-character uppercase hex Xcode object ID."""
    return hashlib.sha1(seed.encode("utf-8")).hexdigest()[:24].upper()


def collect_files(rel_dir: str, suffixes: tuple[str, ...]) -> list[str]:
    base = ROOT / rel_dir
    result: list[str] = []
    for path in sorted(base.rglob("*")):
        if path.is_file() and path.suffix in suffixes:
            result.append(path.relative_to(ROOT).as_posix())
    return result


def file_type_for(path: str) -> str:
    if path.endswith(".swift"):
        return "sourcecode.swift"
    if path.endswith(".xcassets"):
        return "folder.assetcatalog"
    if path.endswith(".plist"):
        return "text.plist.xml"
    if path.endswith(".entitlements"):
        return "text.plist.entitlements"
    if path.endswith(".xcconfig"):
        return "text.xcconfig"
    if path.endswith(".framework"):
        return "wrapper.framework"
    if path.endswith(".tbd"):
        return "sourcecode.text-based-dylib-definition"
    return "text"


def quote(val: str) -> str:
    if val == "":
        return '""'
    safe = all(c.isalnum() or c in "._/$" for c in val)
    if safe:
        return val
    escaped = val.replace("\\", "\\\\").replace('"', '\\"')
    return f'"{escaped}"'


def generate_pbxproj() -> str:
    shared_swift = collect_files("Shared", (".swift",))
    app_swift = collect_files("MacFirewall", (".swift",))
    ext_swift = collect_files("MacFirewallExtension", (".swift",))
    test_swift = collect_files("MacFirewallTests", (".swift",))

    config_files = [
        "Config/Shared.xcconfig",
        "Config/Signing.xcconfig",
        "Config/LocalDev.xcconfig",
    ]
    support_files = [
        "MacFirewall/Info.plist",
        "MacFirewall/Entitlements/MacFirewall.entitlements",
        "MacFirewall/Entitlements/MacFirewall-Local.entitlements",
        "MacFirewallExtension/Info.plist",
        "MacFirewallExtension/Entitlements/MacFirewallExtension.entitlements",
        "MacFirewallExtension/Entitlements/MacFirewallExtension-Local.entitlements",
    ]
    asset_catalog = "MacFirewall/Assets.xcassets"

    sdk_frameworks = [
        ("NetworkExtension.framework", "System/Library/Frameworks/NetworkExtension.framework"),
        ("SystemExtensions.framework", "System/Library/Frameworks/SystemExtensions.framework"),
        ("ServiceManagement.framework", "System/Library/Frameworks/ServiceManagement.framework"),
        ("Security.framework", "System/Library/Frameworks/Security.framework"),
        ("libsqlite3.tbd", "usr/lib/libsqlite3.tbd"),
    ]

    # Object IDs
    project_id = make_id("PBXProject:MacFirewall")
    main_group_id = make_id("PBXGroup:Main")
    products_group_id = make_id("PBXGroup:Products")
    frameworks_group_id = make_id("PBXGroup:Frameworks")

    app_target_id = make_id("PBXNativeTarget:MacFirewall")
    ext_target_id = make_id("PBXNativeTarget:MacFirewallExtension")
    test_target_id = make_id("PBXNativeTarget:MacFirewallTests")

    app_product_id = make_id("Product:MacFirewall.app")
    ext_product_id = make_id("Product:MacFirewallExtension.systemextension")
    test_product_id = make_id("Product:MacFirewallTests.xctest")

    # Build phases
    app_sources_phase = make_id("Phase:App:Sources")
    app_frameworks_phase = make_id("Phase:App:Frameworks")
    app_resources_phase = make_id("Phase:App:Resources")
    app_embed_ext_phase = make_id("Phase:App:EmbedSystemExtensions")

    ext_sources_phase = make_id("Phase:Ext:Sources")
    ext_frameworks_phase = make_id("Phase:Ext:Frameworks")
    ext_resources_phase = make_id("Phase:Ext:Resources")

    test_sources_phase = make_id("Phase:Test:Sources")
    test_frameworks_phase = make_id("Phase:Test:Frameworks")
    test_resources_phase = make_id("Phase:Test:Resources")

    # Target dependencies
    dep_app_ext_proxy = make_id("ContainerItemProxy:App->Ext")
    dep_app_ext = make_id("TargetDependency:App->Ext")
    dep_test_app_proxy = make_id("ContainerItemProxy:Test->App")
    dep_test_app = make_id("TargetDependency:Test->App")

    # File references map: rel_path -> ref_id
    file_refs: dict[str, str] = {}
    all_local_files = (
        shared_swift + app_swift + ext_swift + test_swift + config_files + support_files + [asset_catalog]
    )
    for rel in all_local_files:
        file_refs[rel] = make_id(f"FileRef:{rel}")

    sdk_refs: dict[str, str] = {}
    for name, sdk_path in sdk_frameworks:
        sdk_refs[name] = make_id(f"SDKRef:{sdk_path}")

    # BuildFile entries
    build_files: list[tuple[str, str, str, str | None]] = []  # (bf_id, file_ref_id, comment, settings)

    def add_bf(scope: str, ref_id: str, comment: str, settings: str | None = None) -> str:
        bf_id = make_id(f"BuildFile:{scope}:{ref_id}")
        build_files.append((bf_id, ref_id, comment, settings))
        return bf_id

    app_source_bfs = [add_bf("AppSrc", file_refs[p], f"{Path(p).name} in Sources") for p in app_swift + shared_swift]
    ext_source_bfs = [add_bf("ExtSrc", file_refs[p], f"{Path(p).name} in Sources") for p in ext_swift + shared_swift]
    test_source_bfs = [add_bf("TestSrc", file_refs[p], f"{Path(p).name} in Sources") for p in test_swift]

    app_resource_bfs = [add_bf("AppRes", file_refs[asset_catalog], "Assets.xcassets in Resources")]

    app_fw_bfs = [
        add_bf("AppFW", sdk_refs["NetworkExtension.framework"], "NetworkExtension.framework in Frameworks"),
        add_bf("AppFW", sdk_refs["SystemExtensions.framework"], "SystemExtensions.framework in Frameworks"),
        add_bf("AppFW", sdk_refs["ServiceManagement.framework"], "ServiceManagement.framework in Frameworks"),
        add_bf("AppFW", sdk_refs["libsqlite3.tbd"], "libsqlite3.tbd in Frameworks"),
    ]
    ext_fw_bfs = [
        add_bf("ExtFW", sdk_refs["NetworkExtension.framework"], "NetworkExtension.framework in Frameworks"),
        add_bf("ExtFW", sdk_refs["Security.framework"], "Security.framework in Frameworks"),
    ]
    embed_ext_bf = add_bf(
        "AppEmbedExt",
        ext_product_id,
        "MacFirewallExtension.systemextension in Embed System Extensions",
        settings="ATTRIBUTES = (CodeSignOnCopy, RemoveHeadersOnCopy, ); ",
    )

    # Build hierarchical PBXGroup tree for local files
    tree: dict = {}
    for rel in all_local_files:
        parts = rel.split("/")
        node = tree
        for folder in parts[:-1]:
            node = node.setdefault(folder, {})
        node[parts[-1]] = file_refs[rel]

    groups_out: list[str] = []

    def emit_group(name: str, node: dict, path_prefix: str) -> str:
        gid = make_id(f"PBXGroup:{path_prefix}")
        children_entries: list[str] = []
        # Folders first, then files
        for key in sorted(node.keys(), key=lambda k: (0 if isinstance(node[k], dict) else 1, k)):
            val = node[key]
            if isinstance(val, dict):
                child_gid = emit_group(key, val, f"{path_prefix}/{key}")
                children_entries.append(f"\t\t\t\t{child_gid} /* {key} */,")
            else:
                children_entries.append(f"\t\t\t\t{val} /* {key} */,")
        block = [
            f"\t\t{gid} /* {name} */ = {{",
            "\t\t\tisa = PBXGroup;",
            "\t\t\tchildren = (",
            *children_entries,
            "\t\t\t);",
            f"\t\t\tpath = {quote(name)};",
            '\t\t\tsourceTree = "<group>";',
            "\t\t};",
        ]
        groups_out.append("\n".join(block))
        return gid

    top_group_ids: list[tuple[str, str]] = []
    for top_name in ["Config", "Shared", "MacFirewall", "MacFirewallExtension", "MacFirewallTests"]:
        if top_name in tree:
            gid = emit_group(top_name, tree[top_name], top_name)
            top_group_ids.append((gid, top_name))

    # Build Configurations
    cfg_shared_ref = file_refs["Config/Shared.xcconfig"]
    cfg_local_ref = file_refs["Config/LocalDev.xcconfig"]

    proj_cfg_list = make_id("CfgList:Project")
    app_cfg_list = make_id("CfgList:App")
    ext_cfg_list = make_id("CfgList:Ext")
    test_cfg_list = make_id("CfgList:Test")

    def emit_build_config(
        cfg_id: str,
        name: str,
        base_cfg_ref: str | None,
        settings: dict[str, str | list[str]],
    ) -> str:
        lines = [
            f"\t\t{cfg_id} /* {name} */ = {{",
            "\t\t\tisa = XCBuildConfiguration;",
        ]
        if base_cfg_ref:
            lines.append(f"\t\t\tbaseConfigurationReference = {base_cfg_ref};")
        lines.append("\t\t\tbuildSettings = {")
        for k in sorted(settings.keys()):
            v = settings[k]
            if isinstance(v, list):
                lines.append(f"\t\t\t\t{k} = (")
                for item in v:
                    lines.append(f"\t\t\t\t\t{quote(item)},")
                lines.append("\t\t\t\t);")
            else:
                lines.append(f"\t\t\t\t{k} = {quote(v)};")
        lines.extend([
            "\t\t\t};",
            f"\t\t\tname = {quote(name)};",
            "\t\t};",
        ])
        return "\n".join(lines)

    proj_common = {
        "ALWAYS_SEARCH_USER_PATHS": "NO",
        "CLANG_ENABLE_MODULES": "YES",
        "CLANG_ENABLE_OBJC_ARC": "YES",
        "COPY_PHASE_STRIP": "NO",
        "ENABLE_STRICT_OBJC_MSGSEND": "YES",
        "GCC_NO_COMMON_BLOCKS": "YES",
        "MACOSX_DEPLOYMENT_TARGET": "14.0",
        "SDKROOT": "macosx",
        "SWIFT_VERSION": "5.0",
    }
    proj_debug = {
        **proj_common,
        "DEBUG_INFORMATION_FORMAT": "dwarf",
        "ENABLE_TESTABILITY": "YES",
        "GCC_OPTIMIZATION_LEVEL": "0",
        "MTL_ENABLE_DEBUG_INFO": "INCLUDE_SOURCE",
        "ONLY_ACTIVE_ARCH": "YES",
        "SWIFT_ACTIVE_COMPILATION_CONDITIONS": "DEBUG",
        "SWIFT_OPTIMIZATION_LEVEL": "-Onone",
    }
    proj_release = {
        **proj_common,
        "DEBUG_INFORMATION_FORMAT": "dwarf-with-dsym",
        "ENABLE_NS_ASSERTIONS": "NO",
        "SWIFT_COMPILATION_MODE": "wholemodule",
        "SWIFT_OPTIMIZATION_LEVEL": "-O",
    }
    proj_local = {
        **proj_debug,
        "SWIFT_ACTIVE_COMPILATION_CONDITIONS": "DEBUG LOCAL_DEV",
    }

    app_common = {
        "ASSETCATALOG_COMPILER_APPICON_NAME": "AppIcon",
        "ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME": "AccentColor",
        "COMBINE_HIDPI_IMAGES": "YES",
        "ENABLE_PREVIEWS": "YES",
        "INFOPLIST_FILE": "MacFirewall/Info.plist",
        "LD_RUNPATH_SEARCH_PATHS": ["$(inherited)", "@executable_path/../Frameworks"],
        "PRODUCT_BUNDLE_IDENTIFIER": "$(APP_BUNDLE_ID)",
        "PRODUCT_NAME": "MacFirewall",
    }
    app_debug = {**app_common, "CODE_SIGN_ENTITLEMENTS": "MacFirewall/Entitlements/MacFirewall.entitlements"}
    app_release = {**app_common, "CODE_SIGN_ENTITLEMENTS": "MacFirewall/Entitlements/MacFirewall.entitlements"}
    app_local = {**app_common, "CODE_SIGN_ENTITLEMENTS": "MacFirewall/Entitlements/MacFirewall-Local.entitlements"}

    ext_common = {
        "INFOPLIST_FILE": "MacFirewallExtension/Info.plist",
        "LD_RUNPATH_SEARCH_PATHS": ["$(inherited)", "@executable_path/../Frameworks", "@executable_path/../../../../Frameworks"],
        "PRODUCT_BUNDLE_IDENTIFIER": "$(EXTENSION_BUNDLE_ID)",
        "PRODUCT_NAME": "$(EXTENSION_BUNDLE_ID)",
        "SKIP_INSTALL": "YES",
    }
    ext_debug = {**ext_common, "CODE_SIGN_ENTITLEMENTS": "MacFirewallExtension/Entitlements/MacFirewallExtension.entitlements"}
    ext_release = {**ext_common, "CODE_SIGN_ENTITLEMENTS": "MacFirewallExtension/Entitlements/MacFirewallExtension.entitlements"}
    ext_local = {**ext_common, "CODE_SIGN_ENTITLEMENTS": "MacFirewallExtension/Entitlements/MacFirewallExtension-Local.entitlements"}

    test_common = {
        "BUNDLE_LOADER": "$(TEST_HOST)",
        "GENERATE_INFOPLIST_FILE": "YES",
        "PRODUCT_BUNDLE_IDENTIFIER": "$(APP_BUNDLE_ID).tests",
        "PRODUCT_NAME": "$(TARGET_NAME)",
        "TEST_HOST": "$(BUILT_PRODUCTS_DIR)/MacFirewall.app/Contents/MacOS/MacFirewall",
    }

    cfg_blocks = [
        emit_build_config(make_id("Cfg:Project:Debug"), "Debug", cfg_shared_ref, proj_debug),
        emit_build_config(make_id("Cfg:Project:Release"), "Release", cfg_shared_ref, proj_release),
        emit_build_config(make_id("Cfg:Project:LocalDev"), "LocalDev", cfg_local_ref, proj_local),
        emit_build_config(make_id("Cfg:App:Debug"), "Debug", None, app_debug),
        emit_build_config(make_id("Cfg:App:Release"), "Release", None, app_release),
        emit_build_config(make_id("Cfg:App:LocalDev"), "LocalDev", None, app_local),
        emit_build_config(make_id("Cfg:Ext:Debug"), "Debug", None, ext_debug),
        emit_build_config(make_id("Cfg:Ext:Release"), "Release", None, ext_release),
        emit_build_config(make_id("Cfg:Ext:LocalDev"), "LocalDev", None, ext_local),
        emit_build_config(make_id("Cfg:Test:Debug"), "Debug", None, test_common),
        emit_build_config(make_id("Cfg:Test:Release"), "Release", None, test_common),
        emit_build_config(make_id("Cfg:Test:LocalDev"), "LocalDev", None, test_common),
    ]

    def emit_cfg_list(list_id: str, prefix: str, comment: str) -> str:
        return "\n".join([
            f"\t\t{list_id} /* {comment} */ = {{",
            "\t\t\tisa = XCConfigurationList;",
            "\t\t\tbuildConfigurations = (",
            f"\t\t\t\t{make_id(f'Cfg:{prefix}:Debug')} /* Debug */,",
            f"\t\t\t\t{make_id(f'Cfg:{prefix}:Release')} /* Release */,",
            f"\t\t\t\t{make_id(f'Cfg:{prefix}:LocalDev')} /* LocalDev */,",
            "\t\t\t);",
            "\t\t\tdefaultConfigurationIsVisible = 0;",
            "\t\t\tdefaultConfigurationName = Debug;",
            "\t\t};",
        ])

    # Assemble PBXFileReference entries
    file_ref_lines = []
    for rel in all_local_files:
        ref_id = file_refs[rel]
        name = Path(rel).name
        ftype = file_type_for(rel)
        file_ref_lines.append(
            f'\t\t{ref_id} /* {name} */ = {{isa = PBXFileReference; lastKnownFileType = {ftype}; path = {quote(name)}; sourceTree = "<group>"; }};'
        )
    for name, sdk_path in sdk_frameworks:
        ref_id = sdk_refs[name]
        ftype = file_type_for(name)
        file_ref_lines.append(
            f"\t\t{ref_id} /* {name} */ = {{isa = PBXFileReference; lastKnownFileType = {ftype}; name = {quote(name)}; path = {quote(sdk_path)}; sourceTree = SDKROOT; }};"
        )

    # Product file references
    file_ref_lines.append(
        f'\t\t{app_product_id} /* MacFirewall.app */ = {{isa = PBXFileReference; explicitFileType = wrapper.application; includeInIndex = 0; path = MacFirewall.app; sourceTree = BUILT_PRODUCTS_DIR; }};'
    )
    file_ref_lines.append(
        f'\t\t{ext_product_id} /* com.macfirewall.app.extension.systemextension */ = {{isa = PBXFileReference; explicitFileType = "wrapper.system-extension"; includeInIndex = 0; path = com.macfirewall.app.extension.systemextension; sourceTree = BUILT_PRODUCTS_DIR; }};'
    )
    file_ref_lines.append(
        f'\t\t{test_product_id} /* MacFirewallTests.xctest */ = {{isa = PBXFileReference; explicitFileType = wrapper.cfbundle; includeInIndex = 0; path = MacFirewallTests.xctest; sourceTree = BUILT_PRODUCTS_DIR; }};'
    )

    # Assemble PBXBuildFile entries
    bf_lines = []
    for bf_id, ref_id, comment, settings in build_files:
        settings_part = f"settings = {{{settings}}}; " if settings else ""
        bf_lines.append(
            f"\t\t{bf_id} /* {comment} */ = {{isa = PBXBuildFile; fileRef = {ref_id}; {settings_part}}};"
        )

    def format_id_list(ids: list[str]) -> str:
        return "\n".join(f"\t\t\t\t{i}," for i in ids)

    pbx = f"""// !$*UTF8*$!
{{
\tarchiveVersion = 1;
\tclasses = {{
\t}};
\tobjectVersion = 56;
\tobjects = {{

/* Begin PBXBuildFile section */
{chr(10).join(bf_lines)}
/* End PBXBuildFile section */

/* Begin PBXContainerItemProxy section */
\t\t{dep_app_ext_proxy} /* PBXContainerItemProxy */ = {{
\t\t\tisa = PBXContainerItemProxy;
\t\t\tcontainerPortal = {project_id} /* Project object */;
\t\t\tproxyType = 1;
\t\t\tremoteGlobalIDString = {ext_target_id};
\t\t\tremoteInfo = MacFirewallExtension;
\t\t}};
\t\t{dep_test_app_proxy} /* PBXContainerItemProxy */ = {{
\t\t\tisa = PBXContainerItemProxy;
\t\t\tcontainerPortal = {project_id} /* Project object */;
\t\t\tproxyType = 1;
\t\t\tremoteGlobalIDString = {app_target_id};
\t\t\tremoteInfo = MacFirewall;
\t\t}};
/* End PBXContainerItemProxy section */

/* Begin PBXCopyFilesBuildPhase section */
\t\t{app_embed_ext_phase} /* Embed System Extensions */ = {{
\t\t\tisa = PBXCopyFilesBuildPhase;
\t\t\tbuildActionMask = 2147483647;
\t\t\tdstPath = Contents/Library/SystemExtensions;
\t\t\tdstSubfolderSpec = 1;
\t\t\tfiles = (
\t\t\t\t{embed_ext_bf} /* MacFirewallExtension.systemextension in Embed System Extensions */,
\t\t\t);
\t\t\tname = "Embed System Extensions";
\t\t\trunOnlyForDeploymentPostprocessing = 0;
\t\t}};
/* End PBXCopyFilesBuildPhase section */

/* Begin PBXFileReference section */
{chr(10).join(file_ref_lines)}
/* End PBXFileReference section */

/* Begin PBXFrameworksBuildPhase section */
\t\t{app_frameworks_phase} /* Frameworks */ = {{
\t\t\tisa = PBXFrameworksBuildPhase;
\t\t\tbuildActionMask = 2147483647;
\t\t\tfiles = (
{format_id_list(app_fw_bfs)}
\t\t\t);
\t\t\trunOnlyForDeploymentPostprocessing = 0;
\t\t}};
\t\t{ext_frameworks_phase} /* Frameworks */ = {{
\t\t\tisa = PBXFrameworksBuildPhase;
\t\t\tbuildActionMask = 2147483647;
\t\t\tfiles = (
{format_id_list(ext_fw_bfs)}
\t\t\t);
\t\t\trunOnlyForDeploymentPostprocessing = 0;
\t\t}};
\t\t{test_frameworks_phase} /* Frameworks */ = {{
\t\t\tisa = PBXFrameworksBuildPhase;
\t\t\tbuildActionMask = 2147483647;
\t\t\tfiles = (
\t\t\t);
\t\t\trunOnlyForDeploymentPostprocessing = 0;
\t\t}};
/* End PBXFrameworksBuildPhase section */

/* Begin PBXGroup section */
\t\t{main_group_id} = {{
\t\t\tisa = PBXGroup;
\t\t\tchildren = (
{chr(10).join(f"\t\t\t\t{gid} /* {name} */," for gid, name in top_group_ids)}
\t\t\t\t{frameworks_group_id} /* Frameworks */,
\t\t\t\t{products_group_id} /* Products */,
\t\t\t);
\t\t\tsourceTree = "<group>";
\t\t}};
\t\t{products_group_id} /* Products */ = {{
\t\t\tisa = PBXGroup;
\t\t\tchildren = (
\t\t\t\t{app_product_id} /* MacFirewall.app */,
\t\t\t\t{ext_product_id} /* MacFirewallExtension.systemextension */,
\t\t\t\t{test_product_id} /* MacFirewallTests.xctest */,
\t\t\t);
\t\t\tname = Products;
\t\t\tsourceTree = "<group>";
\t\t}};
\t\t{frameworks_group_id} /* Frameworks */ = {{
\t\t\tisa = PBXGroup;
\t\t\tchildren = (
{chr(10).join(f"\t\t\t\t{sdk_refs[name]} /* {name} */," for name, _ in sdk_frameworks)}
\t\t\t);
\t\t\tname = Frameworks;
\t\t\tsourceTree = "<group>";
\t\t}};
{chr(10).join(groups_out)}
/* End PBXGroup section */

/* Begin PBXNativeTarget section */
\t\t{app_target_id} /* MacFirewall */ = {{
\t\t\tisa = PBXNativeTarget;
\t\t\tbuildConfigurationList = {app_cfg_list} /* Build configuration list for PBXNativeTarget "MacFirewall" */;
\t\t\tbuildPhases = (
\t\t\t\t{app_sources_phase} /* Sources */,
\t\t\t\t{app_frameworks_phase} /* Frameworks */,
\t\t\t\t{app_resources_phase} /* Resources */,
\t\t\t\t{app_embed_ext_phase} /* Embed System Extensions */,
\t\t\t);
\t\t\tbuildRules = (
\t\t\t);
\t\t\tdependencies = (
\t\t\t\t{dep_app_ext} /* PBXTargetDependency */,
\t\t\t);
\t\t\tname = MacFirewall;
\t\t\tproductName = MacFirewall;
\t\t\tproductReference = {app_product_id} /* MacFirewall.app */;
\t\t\tproductType = "com.apple.product-type.application";
\t\t}};
\t\t{ext_target_id} /* MacFirewallExtension */ = {{
\t\t\tisa = PBXNativeTarget;
\t\t\tbuildConfigurationList = {ext_cfg_list} /* Build configuration list for PBXNativeTarget "MacFirewallExtension" */;
\t\t\tbuildPhases = (
\t\t\t\t{ext_sources_phase} /* Sources */,
\t\t\t\t{ext_frameworks_phase} /* Frameworks */,
\t\t\t\t{ext_resources_phase} /* Resources */,
\t\t\t);
\t\t\tbuildRules = (
\t\t\t);
\t\t\tdependencies = (
\t\t\t);
\t\t\tname = MacFirewallExtension;
\t\t\tproductName = MacFirewallExtension;
\t\t\tproductReference = {ext_product_id} /* MacFirewallExtension.systemextension */;
\t\t\tproductType = "com.apple.product-type.system-extension";
\t\t}};
\t\t{test_target_id} /* MacFirewallTests */ = {{
\t\t\tisa = PBXNativeTarget;
\t\t\tbuildConfigurationList = {test_cfg_list} /* Build configuration list for PBXNativeTarget "MacFirewallTests" */;
\t\t\tbuildPhases = (
\t\t\t\t{test_sources_phase} /* Sources */,
\t\t\t\t{test_frameworks_phase} /* Frameworks */,
\t\t\t\t{test_resources_phase} /* Resources */,
\t\t\t);
\t\t\tbuildRules = (
\t\t\t);
\t\t\tdependencies = (
\t\t\t\t{dep_test_app} /* PBXTargetDependency */,
\t\t\t);
\t\t\tname = MacFirewallTests;
\t\t\tproductName = MacFirewallTests;
\t\t\tproductReference = {test_product_id} /* MacFirewallTests.xctest */;
\t\t\tproductType = "com.apple.product-type.bundle.unit-test";
\t\t}};
/* End PBXNativeTarget section */

/* Begin PBXProject section */
\t\t{project_id} /* Project object */ = {{
\t\t\tisa = PBXProject;
\t\t\tattributes = {{
\t\t\t\tBuildIndependentTargetsInParallel = 1;
\t\t\t\tLastSwiftUpdateCheck = 1540;
\t\t\t\tLastUpgradeCheck = 1540;
\t\t\t\tTargetAttributes = {{
\t\t\t\t\t{app_target_id} = {{
\t\t\t\t\t\tCreatedOnToolsVersion = 15.4;
\t\t\t\t\t}};
\t\t\t\t\t{ext_target_id} = {{
\t\t\t\t\t\tCreatedOnToolsVersion = 15.4;
\t\t\t\t\t}};
\t\t\t\t\t{test_target_id} = {{
\t\t\t\t\t\tCreatedOnToolsVersion = 15.4;
\t\t\t\t\t\tTestTargetID = {app_target_id};
\t\t\t\t\t}};
\t\t\t\t}};
\t\t\t}};
\t\t\tbuildConfigurationList = {proj_cfg_list} /* Build configuration list for PBXProject "MacFirewall" */;
\t\t\tcompatibilityVersion = "Xcode 14.0";
\t\t\tdevelopmentRegion = en;
\t\t\thasScannedForEncodings = 0;
\t\t\tknownRegions = (
\t\t\t\ten,
\t\t\t\tBase,
\t\t\t);
\t\t\tmainGroup = {main_group_id};
\t\t\tproductRefGroup = {products_group_id} /* Products */;
\t\t\tprojectDirPath = "";
\t\t\tprojectRoot = "";
\t\t\ttargets = (
\t\t\t\t{app_target_id} /* MacFirewall */,
\t\t\t\t{ext_target_id} /* MacFirewallExtension */,
\t\t\t\t{test_target_id} /* MacFirewallTests */,
\t\t\t);
\t\t}};
/* End PBXProject section */

/* Begin PBXResourcesBuildPhase section */
\t\t{app_resources_phase} /* Resources */ = {{
\t\t\tisa = PBXResourcesBuildPhase;
\t\t\tbuildActionMask = 2147483647;
\t\t\tfiles = (
{format_id_list(app_resource_bfs)}
\t\t\t);
\t\t\trunOnlyForDeploymentPostprocessing = 0;
\t\t}};
\t\t{ext_resources_phase} /* Resources */ = {{
\t\t\tisa = PBXResourcesBuildPhase;
\t\t\tbuildActionMask = 2147483647;
\t\t\tfiles = (
\t\t\t);
\t\t\trunOnlyForDeploymentPostprocessing = 0;
\t\t}};
\t\t{test_resources_phase} /* Resources */ = {{
\t\t\tisa = PBXResourcesBuildPhase;
\t\t\tbuildActionMask = 2147483647;
\t\t\tfiles = (
\t\t\t);
\t\t\trunOnlyForDeploymentPostprocessing = 0;
\t\t}};
/* End PBXResourcesBuildPhase section */

/* Begin PBXSourcesBuildPhase section */
\t\t{app_sources_phase} /* Sources */ = {{
\t\t\tisa = PBXSourcesBuildPhase;
\t\t\tbuildActionMask = 2147483647;
\t\t\tfiles = (
{format_id_list(app_source_bfs)}
\t\t\t);
\t\t\trunOnlyForDeploymentPostprocessing = 0;
\t\t}};
\t\t{ext_sources_phase} /* Sources */ = {{
\t\t\tisa = PBXSourcesBuildPhase;
\t\t\tbuildActionMask = 2147483647;
\t\t\tfiles = (
{format_id_list(ext_source_bfs)}
\t\t\t);
\t\t\trunOnlyForDeploymentPostprocessing = 0;
\t\t}};
\t\t{test_sources_phase} /* Sources */ = {{
\t\t\tisa = PBXSourcesBuildPhase;
\t\t\tbuildActionMask = 2147483647;
\t\t\tfiles = (
{format_id_list(test_source_bfs)}
\t\t\t);
\t\t\trunOnlyForDeploymentPostprocessing = 0;
\t\t}};
/* End PBXSourcesBuildPhase section */

/* Begin PBXTargetDependency section */
\t\t{dep_app_ext} /* PBXTargetDependency */ = {{
\t\t\tisa = PBXTargetDependency;
\t\t\ttarget = {ext_target_id} /* MacFirewallExtension */;
\t\t\ttargetProxy = {dep_app_ext_proxy} /* PBXContainerItemProxy */;
\t\t}};
\t\t{dep_test_app} /* PBXTargetDependency */ = {{
\t\t\tisa = PBXTargetDependency;
\t\t\ttarget = {app_target_id} /* MacFirewall */;
\t\t\ttargetProxy = {dep_test_app_proxy} /* PBXContainerItemProxy */;
\t\t}};
/* End PBXTargetDependency section */

/* Begin XCBuildConfiguration section */
{chr(10).join(cfg_blocks)}
/* End XCBuildConfiguration section */

/* Begin XCConfigurationList section */
{emit_cfg_list(proj_cfg_list, "Project", 'Build configuration list for PBXProject "MacFirewall"')}
{emit_cfg_list(app_cfg_list, "App", 'Build configuration list for PBXNativeTarget "MacFirewall"')}
{emit_cfg_list(ext_cfg_list, "Ext", 'Build configuration list for PBXNativeTarget "MacFirewallExtension"')}
{emit_cfg_list(test_cfg_list, "Test", 'Build configuration list for PBXNativeTarget "MacFirewallTests"')}
/* End XCConfigurationList section */
\t}};
\trootObject = {project_id} /* Project object */;
}}
"""
    return pbx


def generate_scheme(run_config: str, archive_config: str) -> str:
    app_target_id = make_id("PBXNativeTarget:MacFirewall")
    test_target_id = make_id("PBXNativeTarget:MacFirewallTests")

    return f"""<?xml version="1.0" encoding="UTF-8"?>
<Scheme
   LastUpgradeVersion = "1540"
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
            <BuildableReference
               BuildableIdentifier = "primary"
               BlueprintIdentifier = "{app_target_id}"
               BuildableName = "MacFirewall.app"
               BlueprintName = "MacFirewall"
               ReferencedContainer = "container:MacFirewall.xcodeproj">
            </BuildableReference>
         </BuildActionEntry>
      </BuildActionEntries>
   </BuildAction>
   <TestAction
      buildConfiguration = "{run_config}"
      selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB"
      selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB"
      shouldUseLaunchSchemeArgsEnv = "YES">
      <Testables>
         <TestableReference
            skipped = "NO">
            <BuildableReference
               BuildableIdentifier = "primary"
               BlueprintIdentifier = "{test_target_id}"
               BuildableName = "MacFirewallTests.xctest"
               BlueprintName = "MacFirewallTests"
               ReferencedContainer = "container:MacFirewall.xcodeproj">
            </BuildableReference>
         </TestableReference>
      </Testables>
   </TestAction>
   <LaunchAction
      buildConfiguration = "{run_config}"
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
         <BuildableReference
            BuildableIdentifier = "primary"
            BlueprintIdentifier = "{app_target_id}"
            BuildableName = "MacFirewall.app"
            BlueprintName = "MacFirewall"
            ReferencedContainer = "container:MacFirewall.xcodeproj">
         </BuildableReference>
      </BuildableProductRunnable>
   </LaunchAction>
   <ProfileAction
      buildConfiguration = "{archive_config}"
      shouldUseLaunchSchemeArgsEnv = "YES"
      savedToolIdentifier = ""
      useCustomWorkingDirectory = "NO"
      debugDocumentVersioning = "YES">
      <BuildableProductRunnable
         runnableDebuggingMode = "0">
         <BuildableReference
            BuildableIdentifier = "primary"
            BlueprintIdentifier = "{app_target_id}"
            BuildableName = "MacFirewall.app"
            BlueprintName = "MacFirewall"
            ReferencedContainer = "container:MacFirewall.xcodeproj">
         </BuildableReference>
      </BuildableProductRunnable>
   </ProfileAction>
   <AnalyzeAction
      buildConfiguration = "{run_config}">
   </AnalyzeAction>
   <ArchiveAction
      buildConfiguration = "{archive_config}"
      revealArchiveInOrganizer = "YES">
   </ArchiveAction>
</Scheme>
"""


def main() -> None:
    XCODEPROJ.mkdir(parents=True, exist_ok=True)
    SCHEMES_DIR.mkdir(parents=True, exist_ok=True)

    pbx_path = XCODEPROJ / "project.pbxproj"
    pbx_path.write_text(generate_pbxproj(), encoding="utf-8")

    (SCHEMES_DIR / "MacFirewall.xcscheme").write_text(
        generate_scheme(run_config="Debug", archive_config="Release"),
        encoding="utf-8",
    )
    (SCHEMES_DIR / "MacFirewall (Local Dev).xcscheme").write_text(
        generate_scheme(run_config="LocalDev", archive_config="LocalDev"),
        encoding="utf-8",
    )

    print(f"Generated {pbx_path.relative_to(ROOT)} and 2 shared schemes.")


if __name__ == "__main__":
    main()
