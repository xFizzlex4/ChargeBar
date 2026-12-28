#!/usr/bin/env python3
import hashlib
import os
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
PROJ = ROOT / "ChargeBar.xcodeproj"
SCHEMES = PROJ / "xcshareddata" / "xcschemes"


def uid(key: str) -> str:
    return hashlib.sha256(key.encode("utf-8")).hexdigest()[:24].upper()


def q(s: str) -> str:
    if s and all(c.isalnum() or c in "._/" for c in s):
        return s
    escaped = s.replace("\\", "\\\\").replace('"', '\\"')
    return f'"{escaped}"'


def main():
    PROJ.mkdir(parents=True, exist_ok=True)
    SCHEMES.mkdir(parents=True, exist_ok=True)

    source_files = [
        "Sources/Shared/ChargeBarModels.swift",
        "Sources/Shared/SharedSnapshotStore.swift",
        "Sources/Shared/WidgetLiveBatteryReader.swift",
        "Sources/Shared/HelperXPCProtocol.swift",
        "Sources/Shared/FocusFilterState.swift",
        "Sources/Shared/DeviceCategoryIcon.swift",
        "Sources/ChargeBar/App/ChargeBarApp.swift",
        "Sources/ChargeBar/App/AppCoordinator.swift",
        "Sources/ChargeBar/App/ScreenshotRenderer.swift",
        "Sources/ChargeBar/Core/IOKitBatteryReader.swift",
        "Sources/ChargeBar/Core/DeviceBatteryMonitor.swift",
        "Sources/ChargeBar/Core/EnergyInsightsMonitor.swift",
        "Sources/ChargeBar/Core/AppProcessController.swift",
        "Sources/ChargeBar/Core/ChargeLimitController.swift",
        "Sources/ChargeBar/Core/NativeChargeLimitClient.swift",
        "Sources/ChargeBar/Core/EnergyModeController.swift",
        "Sources/ChargeBar/Core/AlertEngine.swift",
        "Sources/ChargeBar/Core/MenuBarWattageConfig.swift",
        "Sources/ChargeBar/Core/SettingsStore.swift",
        "Sources/ChargeBar/Core/GameControllerMonitor.swift",
        "Sources/ChargeBar/Core/BatteryHealthHistoryStore.swift",
        "Sources/ChargeBar/Intents/ChargeBarIntents.swift",
        "Sources/ChargeBar/Store/StoreManager.swift",
        "Sources/ChargeBar/UI/MenuBarIconRenderer.swift",
        "Sources/ChargeBar/UI/DynamicIslandAlertWindow.swift",
        "Sources/ChargeBar/UI/DropdownPopoverView.swift",
        "Sources/ChargeBar/UI/AlertsTabView.swift",
        "Sources/ChargeBar/UI/MenuBarSettingsSection.swift",
        "Sources/ChargeBar/UI/BatteryInsightsViews.swift",
        "Sources/ChargeBarHelper/main.swift",
        "Sources/ChargeBarWidgets/ChargeBarWidgets.swift",
    ]

    resource_files = [
        "Resources/ChargeBar-Info.plist",
        "Resources/ChargeBar.entitlements",
        "Resources/ChargeBarWidgets-Info.plist",
        "Resources/ChargeBarWidgets.entitlements",
        "Resources/ChargeBarHelper-Info.plist",
        "Resources/app.chargebar.mac.helper.plist",
        "Resources/AppIcon.icns",
        "Resources/ChargeBarMAS.entitlements",
        "Resources/ChargeBarWidgetsMAS.entitlements",
    ]

    frameworks = [
        ("IOKit.framework", "System/Library/Frameworks/IOKit.framework"),
        ("WidgetKit.framework", "System/Library/Frameworks/WidgetKit.framework"),
        ("ServiceManagement.framework", "System/Library/Frameworks/ServiceManagement.framework"),
        ("ApplicationServices.framework", "System/Library/Frameworks/ApplicationServices.framework"),
        ("SwiftUI.framework", "System/Library/Frameworks/SwiftUI.framework"),
        ("AppIntents.framework", "System/Library/Frameworks/AppIntents.framework"),
        ("Foundation.framework", "System/Library/Frameworks/Foundation.framework"),
        ("GameController.framework", "System/Library/Frameworks/GameController.framework"),
        ("StoreKit.framework", "System/Library/Frameworks/StoreKit.framework"),
    ]

    app_sources = [f for f in source_files if f.startswith("Sources/Shared/") or f.startswith("Sources/ChargeBar/")]
    widget_sources = [
        "Sources/Shared/ChargeBarModels.swift",
        "Sources/Shared/DeviceCategoryIcon.swift",
        "Sources/Shared/FocusFilterState.swift",
        "Sources/Shared/SharedSnapshotStore.swift",
        "Sources/Shared/WidgetLiveBatteryReader.swift",
        "Sources/ChargeBarWidgets/ChargeBarWidgets.swift",
    ]
    helper_sources = [
        "Sources/Shared/HelperXPCProtocol.swift",
        "Sources/ChargeBarHelper/main.swift",
    ]

    app_frameworks = ["IOKit.framework", "WidgetKit.framework", "ServiceManagement.framework", "ApplicationServices.framework", "AppIntents.framework", "GameController.framework", "StoreKit.framework"]
    widget_frameworks = ["WidgetKit.framework", "SwiftUI.framework", "AppIntents.framework", "IOKit.framework"]
    helper_frameworks = ["IOKit.framework", "Foundation.framework"]

    # File references
    file_refs = []
    for f in source_files:
        file_refs.append((uid(f"fref:{f}"), os.path.basename(f), f, "sourcecode.swift", '"<group>"'))
    for f in resource_files:
        if f.endswith(".entitlements"):
            ftype = "text.plist.entitlements"
        elif f.endswith(".icns"):
            ftype = "image.icns"
        else:
            ftype = "text.plist.xml"
        file_refs.append((uid(f"fref:{f}"), os.path.basename(f), f, ftype, '"<group>"'))
    file_refs.append((uid("fref:Config/Signing.xcconfig"), "Signing.xcconfig", "Config/Signing.xcconfig", "text.xcconfig", '"<group>"'))
    for name, sdk_path in frameworks:
        file_refs.append((uid(f"fwref:{name}"), name, sdk_path, "wrapper.framework", "SDKROOT"))

    # Product references
    prod_app = uid("prod:ChargeBar.app")
    prod_widgets = uid("prod:ChargeBarWidgets.appex")
    prod_helper = uid("prod:app.chargebar.mac.helper")

    # Build files
    build_files = []

    def add_bf(tag, fref_id, name, settings=None):
        bf_id = uid(f"bf:{tag}:{name}")
        build_files.append((bf_id, fref_id, name, settings))
        return bf_id

    app_src_bfs = [add_bf("app_src", uid(f"fref:{f}"), os.path.basename(f)) for f in app_sources]
    widget_src_bfs = [add_bf("widget_src", uid(f"fref:{f}"), os.path.basename(f)) for f in widget_sources]
    helper_src_bfs = [add_bf("helper_src", uid(f"fref:{f}"), os.path.basename(f)) for f in helper_sources]

    app_fw_bfs = [add_bf("app_fw", uid(f"fwref:{n}"), n) for n in app_frameworks]
    widget_fw_bfs = [add_bf("widget_fw", uid(f"fwref:{n}"), n) for n in widget_frameworks]
    helper_fw_bfs = [add_bf("helper_fw", uid(f"fwref:{n}"), n) for n in helper_frameworks]

    embed_widget_bf = add_bf("embed_widget", prod_widgets, "ChargeBarWidgets.appex", "ATTRIBUTES = (RemoveHeadersOnCopy, ); ")
    embed_helper_bf = add_bf("embed_helper", prod_helper, "app.chargebar.mac.helper")
    copy_plist_bf = add_bf("copy_plist", uid("fref:Resources/app.chargebar.mac.helper.plist"), "app.chargebar.mac.helper.plist")
    app_icon_bf = add_bf("app_res", uid("fref:Resources/AppIcon.icns"), "AppIcon.icns")

    # IDs
    proj_id = uid("project:ChargeBar")
    main_group = uid("group:main")
    sources_group = uid("group:Sources")
    resources_group = uid("group:Resources")
    frameworks_group = uid("group:Frameworks")
    products_group = uid("group:Products")

    t_app = uid("target:ChargeBar")
    t_widgets = uid("target:ChargeBarWidgets")
    t_helper = uid("target:ChargeBarHelper")

    p_app_src = uid("phase:app:src")
    p_app_fw = uid("phase:app:fw")
    p_app_embed_ext = uid("phase:app:embed_ext")
    p_app_embed_helper = uid("phase:app:embed_helper")
    p_app_copy_plist = uid("phase:app:copy_plist")
    p_app_resources = uid("phase:app:resources")

    p_widgets_src = uid("phase:widgets:src")
    p_widgets_fw = uid("phase:widgets:fw")

    p_helper_src = uid("phase:helper:src")
    p_helper_fw = uid("phase:helper:fw")

    dep_widgets_proxy = uid("proxy:widgets")
    dep_widgets = uid("dep:widgets")
    dep_helper_proxy = uid("proxy:helper")
    dep_helper = uid("dep:helper")

    # Build configurations
    cfg_proj_dbg = uid("cfg:proj:Debug")
    cfg_proj_rel = uid("cfg:proj:Release")
    cfglist_proj = uid("cfglist:proj")

    cfg_app_dbg = uid("cfg:app:Debug")
    cfg_app_rel = uid("cfg:app:Release")
    cfglist_app = uid("cfglist:app")

    cfg_widgets_dbg = uid("cfg:widgets:Debug")
    cfg_widgets_rel = uid("cfg:widgets:Release")
    cfglist_widgets = uid("cfglist:widgets")

    cfg_helper_dbg = uid("cfg:helper:Debug")
    cfg_helper_rel = uid("cfg:helper:Release")
    cfglist_helper = uid("cfglist:helper")

    def render_settings(d):
        lines = []
        for k, v in d.items():
            if isinstance(v, list):
                items = ", ".join(q(x) for x in v)
                lines.append(f"\t\t\t\t{k} = ({items});")
            else:
                lines.append(f"\t\t\t\t{k} = {q(v)};")
        return "\n".join(lines)

    proj_common = {
        "ALWAYS_SEARCH_USER_PATHS": "NO",
        "ARCHS": "arm64 x86_64",
        "CLANG_ENABLE_MODULES": "YES",
        "CODE_SIGN_IDENTITY": "-",
        "CODE_SIGN_STYLE": "Automatic",
        "PROVISIONING_PROFILE_SPECIFIER": "",
        "DEVELOPMENT_TEAM": "",
        "MACOSX_DEPLOYMENT_TARGET": "15.0",
        "SDKROOT": "macosx",
        "SWIFT_VERSION": "5.0",
    }
    proj_dbg = {**proj_common, "DEBUG_INFORMATION_FORMAT": "dwarf", "GCC_OPTIMIZATION_LEVEL": "0", "ONLY_ACTIVE_ARCH": "YES", "SWIFT_OPTIMIZATION_LEVEL": "-Onone"}
    proj_rel = {**proj_common, "DEBUG_INFORMATION_FORMAT": "dwarf", "DEPLOYMENT_POSTPROCESSING": "YES", "STRIP_INSTALLED_PRODUCT": "YES", "STRIP_STYLE": "all", "ONLY_ACTIVE_ARCH": "NO", "SWIFT_COMPILATION_MODE": "wholemodule", "SWIFT_OPTIMIZATION_LEVEL": "-O", "OTHER_SWIFT_FLAGS": ["$(inherited)", "-debug-prefix-map", "$(SRCROOT)=ChargeBar"]}

    app_common = {
        "CODE_SIGN_ENTITLEMENTS": "Resources/ChargeBar.entitlements",
        "COMBINE_HIDPI_IMAGES": "YES",
        "CURRENT_PROJECT_VERSION": "22",
        "GENERATE_INFOPLIST_FILE": "NO",
        "INFOPLIST_FILE": "Resources/ChargeBar-Info.plist",
        "LD_RUNPATH_SEARCH_PATHS": ["$(inherited)", "@executable_path/../Frameworks"],
        "MARKETING_VERSION": "0.9.7",
        "PRODUCT_BUNDLE_IDENTIFIER": "app.chargebar.mac",
        "PRODUCT_NAME": "ChargeBar",
    }

    widgets_common = {
        "CODE_SIGN_ENTITLEMENTS": "Resources/ChargeBarWidgets.entitlements",
        "CURRENT_PROJECT_VERSION": "22",
        "GENERATE_INFOPLIST_FILE": "NO",
        "INFOPLIST_FILE": "Resources/ChargeBarWidgets-Info.plist",
        "LD_RUNPATH_SEARCH_PATHS": ["$(inherited)", "@executable_path/../Frameworks", "@executable_path/../../../../Frameworks"],
        "MARKETING_VERSION": "0.9.7",
        "PRODUCT_BUNDLE_IDENTIFIER": "app.chargebar.mac.widgets",
        "PRODUCT_NAME": "ChargeBarWidgets",
        "SKIP_INSTALL": "YES",
    }

    helper_common = {
        "CREATE_INFOPLIST_SECTION_IN_BINARY": "YES",
        "CURRENT_PROJECT_VERSION": "22",
        "GENERATE_INFOPLIST_FILE": "NO",
        "INFOPLIST_FILE": "Resources/ChargeBarHelper-Info.plist",
        "MARKETING_VERSION": "0.9.7",
        "PRODUCT_BUNDLE_IDENTIFIER": "app.chargebar.mac.helper",
        "PRODUCT_NAME": "app.chargebar.mac.helper",
        "SKIP_INSTALL": "YES",
    }

    pbx = []
    pbx.append("// !$*UTF8*$!")
    pbx.append("{")
    pbx.append("\tarchiveVersion = 1;")
    pbx.append("\tclasses = {};")
    pbx.append("\tobjectVersion = 56;")
    pbx.append("\tobjects = {")

    # PBXBuildFile
    pbx.append("/* Begin PBXBuildFile section */")
    for bf_id, fref_id, name, settings in build_files:
        s_part = f" settings = {{{settings}}};" if settings else ""
        pbx.append(f"\t\t{bf_id} /* {name} */ = {{isa = PBXBuildFile; fileRef = {fref_id} /* {name} */;{s_part} }};")
    pbx.append("/* End PBXBuildFile section */")

    # PBXContainerItemProxy
    pbx.append("/* Begin PBXContainerItemProxy section */")
    pbx.append(f"\t\t{dep_widgets_proxy} = {{isa = PBXContainerItemProxy; containerPortal = {proj_id}; proxyType = 1; remoteGlobalIDString = {t_widgets}; remoteInfo = ChargeBarWidgets; }};")
    pbx.append(f"\t\t{dep_helper_proxy} = {{isa = PBXContainerItemProxy; containerPortal = {proj_id}; proxyType = 1; remoteGlobalIDString = {t_helper}; remoteInfo = ChargeBarHelper; }};")
    pbx.append("/* End PBXContainerItemProxy section */")

    # PBXCopyFilesBuildPhase
    pbx.append("/* Begin PBXCopyFilesBuildPhase section */")
    pbx.append(f"""\t\t{p_app_embed_ext} /* Embed App Extensions */ = {{
\t\t\tisa = PBXCopyFilesBuildPhase;
\t\t\tbuildActionMask = 2147483647;
\t\t\tdstPath = "";
\t\t\tdstSubfolderSpec = 13;
\t\t\tfiles = (
\t\t\t\t{embed_widget_bf} /* ChargeBarWidgets.appex */,
\t\t\t);
\t\t\tname = "Embed App Extensions";
\t\t\trunOnlyForDeploymentPostprocessing = 0;
\t\t}};""")
    pbx.append(f"""\t\t{p_app_embed_helper} /* Embed Privileged Helper */ = {{
\t\t\tisa = PBXCopyFilesBuildPhase;
\t\t\tbuildActionMask = 2147483647;
\t\t\tdstPath = "Contents/Library/LaunchServices";
\t\t\tdstSubfolderSpec = 1;
\t\t\tfiles = (
\t\t\t\t{embed_helper_bf} /* app.chargebar.mac.helper */,
\t\t\t);
\t\t\tname = "Embed Privileged Helper";
\t\t\trunOnlyForDeploymentPostprocessing = 0;
\t\t}};""")
    pbx.append(f"""\t\t{p_app_copy_plist} /* Copy LaunchDaemon Plist */ = {{
\t\t\tisa = PBXCopyFilesBuildPhase;
\t\t\tbuildActionMask = 2147483647;
\t\t\tdstPath = "Contents/Library/LaunchDaemons";
\t\t\tdstSubfolderSpec = 1;
\t\t\tfiles = (
\t\t\t\t{copy_plist_bf} /* app.chargebar.mac.helper.plist */,
\t\t\t);
\t\t\tname = "Copy LaunchDaemon Plist";
\t\t\trunOnlyForDeploymentPostprocessing = 0;
\t\t}};""")
    pbx.append("/* End PBXCopyFilesBuildPhase section */")

    # PBXResourcesBuildPhase
    pbx.append("/* Begin PBXResourcesBuildPhase section */")
    pbx.append(f"""\t\t{p_app_resources} /* Resources */ = {{
\t\t\tisa = PBXResourcesBuildPhase;
\t\t\tbuildActionMask = 2147483647;
\t\t\tfiles = (
\t\t\t\t{app_icon_bf} /* AppIcon.icns */,
\t\t\t);
\t\t\trunOnlyForDeploymentPostprocessing = 0;
\t\t}};""")
    pbx.append("/* End PBXResourcesBuildPhase section */")

    # PBXFileReference
    pbx.append("/* Begin PBXFileReference section */")
    for fid, name, path, ftype, tree in file_refs:
        pbx.append(f"\t\t{fid} /* {name} */ = {{isa = PBXFileReference; lastKnownFileType = {ftype}; name = {q(name)}; path = {q(path)}; sourceTree = {tree}; }};")
    pbx.append(f"\t\t{prod_app} /* ChargeBar.app */ = {{isa = PBXFileReference; explicitFileType = wrapper.application; includeInIndex = 0; path = ChargeBar.app; sourceTree = BUILT_PRODUCTS_DIR; }};")
    pbx.append(f"\t\t{prod_widgets} /* ChargeBarWidgets.appex */ = {{isa = PBXFileReference; explicitFileType = \"wrapper.app-extension\"; includeInIndex = 0; path = ChargeBarWidgets.appex; sourceTree = BUILT_PRODUCTS_DIR; }};")
    pbx.append(f"\t\t{prod_helper} /* app.chargebar.mac.helper */ = {{isa = PBXFileReference; explicitFileType = \"compiled.mach-o.executable\"; includeInIndex = 0; path = app.chargebar.mac.helper; sourceTree = BUILT_PRODUCTS_DIR; }};")
    pbx.append("/* End PBXFileReference section */")

    # PBXFrameworksBuildPhase
    def render_fw_phase(pid, bfs):
        items = "\n".join(f"\t\t\t\t{b}," for b in bfs)
        return f"\t\t{pid} /* Frameworks */ = {{\n\t\t\tisa = PBXFrameworksBuildPhase;\n\t\t\tbuildActionMask = 2147483647;\n\t\t\tfiles = (\n{items}\n\t\t\t);\n\t\t\trunOnlyForDeploymentPostprocessing = 0;\n\t\t}};"

    pbx.append("/* Begin PBXFrameworksBuildPhase section */")
    pbx.append(render_fw_phase(p_app_fw, app_fw_bfs))
    pbx.append(render_fw_phase(p_widgets_fw, widget_fw_bfs))
    pbx.append(render_fw_phase(p_helper_fw, helper_fw_bfs))
    pbx.append("/* End PBXFrameworksBuildPhase section */")

    # PBXGroup
    def render_group(gid, name, children):
        ch = "\n".join(f"\t\t\t\t{c}," for c in children)
        name_line = f"\t\t\tname = {q(name)};\n" if name else ""
        return f"\t\t{gid} = {{\n\t\t\tisa = PBXGroup;\n\t\t\tchildren = (\n{ch}\n\t\t\t);\n{name_line}\t\t\tsourceTree = \"<group>\";\n\t\t}};"

    pbx.append("/* Begin PBXGroup section */")
    pbx.append(render_group(main_group, None, [sources_group, resources_group, frameworks_group, products_group]))
    pbx.append(render_group(sources_group, "Sources", [uid(f"fref:{f}") for f in source_files]))
    pbx.append(render_group(resources_group, "Resources", [uid(f"fref:{f}") for f in resource_files]))
    pbx.append(render_group(frameworks_group, "Frameworks", [uid(f"fwref:{n}") for n, _ in frameworks]))
    pbx.append(render_group(products_group, "Products", [prod_app, prod_widgets, prod_helper]))
    pbx.append("/* End PBXGroup section */")

    # PBXNativeTarget
    pbx.append("/* Begin PBXNativeTarget section */")
    pbx.append(f"""\t\t{t_app} /* ChargeBar */ = {{
\t\t\tisa = PBXNativeTarget;
\t\t\tbuildConfigurationList = {cfglist_app};
\t\t\tbuildPhases = (
\t\t\t\t{p_app_src},
\t\t\t\t{p_app_fw},
\t\t\t\t{p_app_resources},
\t\t\t\t{p_app_embed_ext},
\t\t\t\t{p_app_embed_helper},
\t\t\t\t{p_app_copy_plist},
\t\t\t);
\t\t\tbuildRules = ();
\t\t\tdependencies = (
\t\t\t\t{dep_widgets},
\t\t\t\t{dep_helper},
\t\t\t);
\t\t\tname = ChargeBar;
\t\t\tproductName = ChargeBar;
\t\t\tproductReference = {prod_app};
\t\t\tproductType = "com.apple.product-type.application";
\t\t}};""")
    pbx.append(f"""\t\t{t_widgets} /* ChargeBarWidgets */ = {{
\t\t\tisa = PBXNativeTarget;
\t\t\tbuildConfigurationList = {cfglist_widgets};
\t\t\tbuildPhases = (
\t\t\t\t{p_widgets_src},
\t\t\t\t{p_widgets_fw},
\t\t\t);
\t\t\tbuildRules = ();
\t\t\tdependencies = ();
\t\t\tname = ChargeBarWidgets;
\t\t\tproductName = ChargeBarWidgets;
\t\t\tproductReference = {prod_widgets};
\t\t\tproductType = "com.apple.product-type.app-extension";
\t\t}};""")
    pbx.append(f"""\t\t{t_helper} /* ChargeBarHelper */ = {{
\t\t\tisa = PBXNativeTarget;
\t\t\tbuildConfigurationList = {cfglist_helper};
\t\t\tbuildPhases = (
\t\t\t\t{p_helper_src},
\t\t\t\t{p_helper_fw},
\t\t\t);
\t\t\tbuildRules = ();
\t\t\tdependencies = ();
\t\t\tname = ChargeBarHelper;
\t\t\tproductName = "app.chargebar.mac.helper";
\t\t\tproductReference = {prod_helper};
\t\t\tproductType = "com.apple.product-type.tool";
\t\t}};""")
    pbx.append("/* End PBXNativeTarget section */")

    # PBXProject
    pbx.append("/* Begin PBXProject section */")
    pbx.append(f"""\t\t{proj_id} /* Project object */ = {{
\t\t\tisa = PBXProject;
\t\t\tattributes = {{
\t\t\t\tBuildIndependentTargetsInParallel = 1;
\t\t\t\tLastSwiftUpdateCheck = 1600;
\t\t\t\tLastUpgradeCheck = 1600;
\t\t\t\tTargetAttributes = {{
\t\t\t\t\t{t_app} = {{ ProvisioningStyle = Automatic; }};
\t\t\t\t\t{t_widgets} = {{ ProvisioningStyle = Automatic; }};
\t\t\t\t\t{t_helper} = {{ ProvisioningStyle = Automatic; }};
\t\t\t\t}};
\t\t\t}};
\t\t\tbuildConfigurationList = {cfglist_proj};
\t\t\tcompatibilityVersion = "Xcode 15.0";
\t\t\tdevelopmentRegion = en;
\t\t\thasScannedForEncodings = 0;
\t\t\tknownRegions = (en, Base);
\t\t\tmainGroup = {main_group};
\t\t\tproductRefGroup = {products_group};
\t\t\tprojectDirPath = "";
\t\t\tprojectRoot = "";
\t\t\ttargets = (
\t\t\t\t{t_app},
\t\t\t\t{t_widgets},
\t\t\t\t{t_helper},
\t\t\t);
\t\t}};""")
    pbx.append("/* End PBXProject section */")

    # PBXSourcesBuildPhase
    def render_src_phase(pid, bfs):
        items = "\n".join(f"\t\t\t\t{b}," for b in bfs)
        return f"\t\t{pid} /* Sources */ = {{\n\t\t\tisa = PBXSourcesBuildPhase;\n\t\t\tbuildActionMask = 2147483647;\n\t\t\tfiles = (\n{items}\n\t\t\t);\n\t\t\trunOnlyForDeploymentPostprocessing = 0;\n\t\t}};"

    pbx.append("/* Begin PBXSourcesBuildPhase section */")
    pbx.append(render_src_phase(p_app_src, app_src_bfs))
    pbx.append(render_src_phase(p_widgets_src, widget_src_bfs))
    pbx.append(render_src_phase(p_helper_src, helper_src_bfs))
    pbx.append("/* End PBXSourcesBuildPhase section */")

    # PBXTargetDependency
    pbx.append("/* Begin PBXTargetDependency section */")
    pbx.append(f"\t\t{dep_widgets} = {{isa = PBXTargetDependency; target = {t_widgets}; targetProxy = {dep_widgets_proxy}; }};")
    pbx.append(f"\t\t{dep_helper} = {{isa = PBXTargetDependency; target = {t_helper}; targetProxy = {dep_helper_proxy}; }};")
    pbx.append("/* End PBXTargetDependency section */")

    # XCBuildConfiguration
    def render_cfg(cid, name, settings):
        return f"\t\t{cid} /* {name} */ = {{\n\t\t\tisa = XCBuildConfiguration;\n\t\t\tbuildSettings = {{\n{render_settings(settings)}\n\t\t\t}};\n\t\t\tname = {name};\n\t\t}};"

    pbx.append("/* Begin XCBuildConfiguration section */")
    pbx.append(render_cfg(cfg_proj_dbg, "Debug", proj_dbg))
    pbx.append(render_cfg(cfg_proj_rel, "Release", proj_rel))
    pbx.append(render_cfg(cfg_app_dbg, "Debug", app_common))
    pbx.append(render_cfg(cfg_app_rel, "Release", app_common))
    pbx.append(render_cfg(cfg_widgets_dbg, "Debug", widgets_common))
    pbx.append(render_cfg(cfg_widgets_rel, "Release", widgets_common))
    pbx.append(render_cfg(cfg_helper_dbg, "Debug", helper_common))
    pbx.append(render_cfg(cfg_helper_rel, "Release", helper_common))
    pbx.append("/* End XCBuildConfiguration section */")

    # XCConfigurationList
    def render_cfglist(lid, dbg, rel):
        return f"\t\t{lid} = {{\n\t\t\tisa = XCConfigurationList;\n\t\t\tbuildConfigurations = (\n\t\t\t\t{dbg},\n\t\t\t\t{rel},\n\t\t\t);\n\t\t\tdefaultConfigurationIsVisible = 0;\n\t\t\tdefaultConfigurationName = Release;\n\t\t}};"

    pbx.append("/* Begin XCConfigurationList section */")
    pbx.append(render_cfglist(cfglist_proj, cfg_proj_dbg, cfg_proj_rel))
    pbx.append(render_cfglist(cfglist_app, cfg_app_dbg, cfg_app_rel))
    pbx.append(render_cfglist(cfglist_widgets, cfg_widgets_dbg, cfg_widgets_rel))
    pbx.append(render_cfglist(cfglist_helper, cfg_helper_dbg, cfg_helper_rel))
    pbx.append("/* End XCConfigurationList section */")

    pbx.append("\t};")
    pbx.append(f"\trootObject = {proj_id};")
    pbx.append("}")


    # ---- Mac App Store targets (sandboxed, no privileged helper) ----
    mas_app_sources = list(app_sources)
    mas_widget_sources = list(widget_sources)
    mas_src_bfs = [add_bf("mas_app_src", uid(f"fref:{f}"), os.path.basename(f)) for f in mas_app_sources]
    mas_widget_src_bfs = [add_bf("mas_widget_src", uid(f"fref:{f}"), os.path.basename(f)) for f in mas_widget_sources]
    mas_fw_bfs = [add_bf("mas_app_fw", uid(f"fwref:{n}"), n) for n in app_frameworks]
    mas_widget_fw_bfs = [add_bf("mas_widget_fw", uid(f"fwref:{n}"), n) for n in widget_frameworks]
    prod_mas = uid("prod:ChargeBarMAS.app")
    prod_mas_widgets = uid("prod:ChargeBarWidgetsMAS.appex")
    mas_embed_widget_bf = add_bf("mas_embed_widget", prod_mas_widgets, "ChargeBarWidgetsMAS.appex", "ATTRIBUTES = (RemoveHeadersOnCopy, ); ")
    mas_icon_bf = add_bf("mas_app_res", uid("fref:Resources/AppIcon.icns"), "AppIcon.icns")

    t_mas = uid("target:ChargeBarMAS")
    t_mas_widgets = uid("target:ChargeBarWidgetsMAS")
    p_mas_src = uid("phase:mas:src")
    p_mas_fw = uid("phase:mas:fw")
    p_mas_res = uid("phase:mas:resources")
    p_mas_embed = uid("phase:mas:embed_ext")
    p_masw_src = uid("phase:maswidgets:src")
    p_masw_fw = uid("phase:maswidgets:fw")
    mas_dep_proxy = uid("proxy:maswidgets")
    mas_dep = uid("dep:maswidgets")

    mas_common = dict(app_common)
    mas_common.update({
        "CODE_SIGN_ENTITLEMENTS": "Resources/ChargeBarMAS.entitlements",
        "PRODUCT_BUNDLE_IDENTIFIER": "app.chargebar.mac",
        "PRODUCT_NAME": "ChargeBarMAS",
        "SWIFT_ACTIVE_COMPILATION_CONDITIONS": "MAS $(inherited)",
        "ENABLE_APP_SANDBOX": "YES",
    })
    masw_common = dict(widgets_common)
    masw_common.update({
        "CODE_SIGN_ENTITLEMENTS": "Resources/ChargeBarWidgetsMAS.entitlements",
        "PRODUCT_NAME": "ChargeBarWidgetsMAS",
        "SWIFT_ACTIVE_COMPILATION_CONDITIONS": "MAS $(inherited)",
    })

    def insert_before(section_end, lines):
        idx = pbx.index(section_end)
        pbx[idx:idx] = lines

    # Rebuild PBXBuildFile entries for the new build files by regenerating that section.
    bf_start = pbx.index("/* Begin PBXBuildFile section */")
    bf_end = pbx.index("/* End PBXBuildFile section */")
    new_bf = []
    for bf_id, fref_id, name, settings in build_files:
        s_part = f" settings = {{{settings}}};" if settings else ""
        new_bf.append(f"\t\t{bf_id} /* {name} */ = {{isa = PBXBuildFile; fileRef = {fref_id} /* {name} */;{s_part} }};")
    pbx[bf_start + 1:bf_end] = new_bf

    insert_before("/* End PBXContainerItemProxy section */", [
        f"\t\t{mas_dep_proxy} = {{isa = PBXContainerItemProxy; containerPortal = {proj_id}; proxyType = 1; remoteGlobalIDString = {t_mas_widgets}; remoteInfo = ChargeBarWidgetsMAS; }};",
    ])
    insert_before("/* End PBXCopyFilesBuildPhase section */", [f"""\t\t{p_mas_embed} /* Embed App Extensions */ = {{
\t\t\tisa = PBXCopyFilesBuildPhase;
\t\t\tbuildActionMask = 2147483647;
\t\t\tdstPath = "";
\t\t\tdstSubfolderSpec = 13;
\t\t\tfiles = (
\t\t\t\t{mas_embed_widget_bf} /* ChargeBarWidgetsMAS.appex */,
\t\t\t);
\t\t\tname = "Embed App Extensions";
\t\t\trunOnlyForDeploymentPostprocessing = 0;
\t\t}};"""])
    insert_before("/* End PBXResourcesBuildPhase section */", [f"""\t\t{p_mas_res} /* Resources */ = {{
\t\t\tisa = PBXResourcesBuildPhase;
\t\t\tbuildActionMask = 2147483647;
\t\t\tfiles = (
\t\t\t\t{mas_icon_bf} /* AppIcon.icns */,
\t\t\t);
\t\t\trunOnlyForDeploymentPostprocessing = 0;
\t\t}};"""])
    insert_before("/* End PBXFileReference section */", [
        f"\t\t{prod_mas} /* ChargeBarMAS.app */ = {{isa = PBXFileReference; explicitFileType = wrapper.application; includeInIndex = 0; path = ChargeBarMAS.app; sourceTree = BUILT_PRODUCTS_DIR; }};",
        f"\t\t{prod_mas_widgets} /* ChargeBarWidgetsMAS.appex */ = {{isa = PBXFileReference; explicitFileType = \"wrapper.app-extension\"; includeInIndex = 0; path = ChargeBarWidgetsMAS.appex; sourceTree = BUILT_PRODUCTS_DIR; }};",
    ])
    insert_before("/* End PBXFrameworksBuildPhase section */", [
        render_fw_phase(p_mas_fw, mas_fw_bfs),
        render_fw_phase(p_masw_fw, mas_widget_fw_bfs),
    ])
    insert_before("/* End PBXNativeTarget section */", [f"""\t\t{t_mas} /* ChargeBarMAS */ = {{
\t\t\tisa = PBXNativeTarget;
\t\t\tbuildConfigurationList = {uid("cfglist:mas")};
\t\t\tbuildPhases = (
\t\t\t\t{p_mas_src},
\t\t\t\t{p_mas_fw},
\t\t\t\t{p_mas_res},
\t\t\t\t{p_mas_embed},
\t\t\t);
\t\t\tbuildRules = ();
\t\t\tdependencies = (
\t\t\t\t{mas_dep},
\t\t\t);
\t\t\tname = ChargeBarMAS;
\t\t\tproductName = ChargeBarMAS;
\t\t\tproductReference = {prod_mas};
\t\t\tproductType = "com.apple.product-type.application";
\t\t}};""", f"""\t\t{t_mas_widgets} /* ChargeBarWidgetsMAS */ = {{
\t\t\tisa = PBXNativeTarget;
\t\t\tbuildConfigurationList = {uid("cfglist:maswidgets")};
\t\t\tbuildPhases = (
\t\t\t\t{p_masw_src},
\t\t\t\t{p_masw_fw},
\t\t\t);
\t\t\tbuildRules = ();
\t\t\tdependencies = ();
\t\t\tname = ChargeBarWidgetsMAS;
\t\t\tproductName = ChargeBarWidgetsMAS;
\t\t\tproductReference = {prod_mas_widgets};
\t\t\tproductType = "com.apple.product-type.app-extension";
\t\t}};"""])
    insert_before("/* End PBXSourcesBuildPhase section */", [
        render_src_phase(p_mas_src, mas_src_bfs),
        render_src_phase(p_masw_src, mas_widget_src_bfs),
    ])
    insert_before("/* End PBXTargetDependency section */", [
        f"\t\t{mas_dep} = {{isa = PBXTargetDependency; target = {t_mas_widgets}; targetProxy = {mas_dep_proxy}; }};",
    ])
    insert_before("/* End XCBuildConfiguration section */", [
        render_cfg(uid("cfg:mas:Debug"), "Debug", mas_common),
        render_cfg(uid("cfg:mas:Release"), "Release", mas_common),
        render_cfg(uid("cfg:maswidgets:Debug"), "Debug", masw_common),
        render_cfg(uid("cfg:maswidgets:Release"), "Release", masw_common),
    ])
    insert_before("/* End XCConfigurationList section */", [
        render_cfglist(uid("cfglist:mas"), uid("cfg:mas:Debug"), uid("cfg:mas:Release")),
        render_cfglist(uid("cfglist:maswidgets"), uid("cfg:maswidgets:Debug"), uid("cfg:maswidgets:Release")),
    ])
    # Products group and project target list (these sections are single multi-line entries)
    for i, line in enumerate(pbx):
        needle = f"\t\t\t\t{prod_helper},\n"
        if needle in line and "isa = PBXGroup" in line:
            pbx[i] = line.replace(needle, needle + f"\t\t\t\t{prod_mas},\n\t\t\t\t{prod_mas_widgets},\n", 1)
            break
    for i, line in enumerate(pbx):
        needle = f"\t\t\t\t{t_helper},\n"
        if needle in line and "targets = (" in line:
            pbx[i] = line.replace(needle, needle + f"\t\t\t\t{t_mas},\n\t\t\t\t{t_mas_widgets},\n", 1)
            break

    (PROJ / "project.pbxproj").write_text("\n".join(pbx) + "\n", encoding="utf-8")

    scheme_xml = f"""<?xml version="1.0" encoding="UTF-8"?>
<Scheme
   LastUpgradeVersion = "1600"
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
               BlueprintIdentifier = "{t_app}"
               BuildableName = "ChargeBar.app"
               BlueprintName = "ChargeBar"
               ReferencedContainer = "container:ChargeBar.xcodeproj">
            </BuildableReference>
         </BuildActionEntry>
      </BuildActionEntries>
   </BuildAction>
   <LaunchAction
      buildConfiguration = "Debug"
      selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB"
      selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB"
      launchStyle = "0"
      useCustomWorkingDirectory = "NO"
      ignoresPersistentStateOnLaunch = "NO"
      debugDocumentVersioning = "YES"
      allowLocationSimulation = "YES">
      <BuildableProductRunnable
         runnableDebuggingMode = "0">
         <BuildableReference
            BuildableIdentifier = "primary"
            BlueprintIdentifier = "{t_app}"
            BuildableName = "ChargeBar.app"
            BlueprintName = "ChargeBar"
            ReferencedContainer = "container:ChargeBar.xcodeproj">
         </BuildableReference>
      </BuildableProductRunnable>
   </LaunchAction>
</Scheme>
"""
    (SCHEMES / "ChargeBar.xcscheme").write_text(scheme_xml, encoding="utf-8")

    mas_scheme = f"""<?xml version="1.0" encoding="UTF-8"?>
<Scheme
   LastUpgradeVersion = "1600"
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
               BlueprintIdentifier = "{uid("target:ChargeBarMAS")}"
               BuildableName = "ChargeBarMAS.app"
               BlueprintName = "ChargeBarMAS"
               ReferencedContainer = "container:ChargeBar.xcodeproj">
            </BuildableReference>
         </BuildActionEntry>
      </BuildActionEntries>
   </BuildAction>
</Scheme>
"""
    (SCHEMES / "ChargeBarMAS.xcscheme").write_text(mas_scheme, encoding="utf-8")
    print("Generated ChargeBar.xcodeproj successfully")


if __name__ == "__main__":
    main()
