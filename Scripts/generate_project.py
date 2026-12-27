#!/usr/bin/env python3
"""Writes XTubeOpus.xcodeproj and its shared schemes from the files on disk.

Only needed after adding files outside Xcode. IDs are derived from paths, so running it again
without changes produces the same project.

    python3 Scripts/generate_project.py
"""

import hashlib
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
PROJECT = "XTubeOpus"

TV = {"SDKROOT": "appletvos", "SUPPORTED_PLATFORMS": "appletvos appletvsimulator", "TARGETED_DEVICE_FAMILY": "3", "TVOS_DEPLOYMENT_TARGET": "17.0"}
PHONE = {"SDKROOT": "iphoneos", "SUPPORTED_PLATFORMS": "iphoneos iphonesimulator", "TARGETED_DEVICE_FAMILY": "1,2", "IPHONEOS_DEPLOYMENT_TARGET": "17.0"}

APPS = [
    {"name": "XTubeOpus", "platform": TV, "tests": "XTubeOpusTests", "ui_tests": "XTubeOpusUITests"},
    {"name": "XTubeOpusCompanion", "platform": PHONE, "tests": "XTubeOpusCompanionTests"},
]
SHARED = "Shared"

FILE_TYPES = {
    ".swift": "sourcecode.swift", ".xcassets": "folder.assetcatalog", ".plist": "text.plist.xml",
    ".md": "net.daringfireball.markdown", ".py": "text.script.python",
}

COMMON = {
    "ALWAYS_SEARCH_USER_PATHS": "NO",
    "CLANG_ANALYZER_NONNULL": "YES",
    "CLANG_ENABLE_MODULES": "YES",
    "CLANG_ENABLE_OBJC_ARC": "YES",
    "CLANG_ENABLE_OBJC_WEAK": "YES",
    "COPY_PHASE_STRIP": "NO",
    "CURRENT_PROJECT_VERSION": "1",
    "ENABLE_STRICT_OBJC_MSGSEND": "YES",
    "ENABLE_USER_SCRIPT_SANDBOXING": "YES",
    "GCC_NO_COMMON_BLOCKS": "YES",
    "MARKETING_VERSION": "1.0",
    "SWIFT_VERSION": "5.0",
}
DEBUG = {
    "DEBUG_INFORMATION_FORMAT": "dwarf",
    "ENABLE_TESTABILITY": "YES",
    "GCC_OPTIMIZATION_LEVEL": "0",
    "ONLY_ACTIVE_ARCH": "YES",
    "SWIFT_ACTIVE_COMPILATION_CONDITIONS": "DEBUG $(inherited)",
    "SWIFT_OPTIMIZATION_LEVEL": "-Onone",
}
RELEASE = {
    "DEBUG_INFORMATION_FORMAT": "dwarf-with-dsym",
    "ENABLE_NS_ASSERTIONS": "NO",
    "SWIFT_COMPILATION_MODE": "wholemodule",
    "VALIDATE_PRODUCT": "YES",
}


def identifier(key):
    return hashlib.sha256(f"{PROJECT}/{key}".encode()).hexdigest()[:24].upper()


class Project:
    """Collects objects, then prints them the way Xcode does."""

    def __init__(self):
        self.objects = {}
        self.comments = {}

    def add(self, isa, key, comment, /, **fields):
        uuid = identifier(f"{isa}/{key}")
        assert uuid not in self.objects, f"duplicate object {isa}/{key}"
        self.objects[uuid] = {"isa": isa, **fields}
        self.comments[uuid] = comment
        return uuid

    def render(self, root):
        lines = ["// !$*UTF8*$!", "{", "\tarchiveVersion = 1;", "\tclasses = {", "\t};", "\tobjectVersion = 56;", "\tobjects = {"]
        for isa in sorted({fields["isa"] for fields in self.objects.values()}):
            lines += ["", f"/* Begin {isa} section */"]
            for uuid, fields in sorted(self.objects.items()):
                if fields["isa"] == isa:
                    if isa in ("PBXBuildFile", "PBXFileReference"):
                        body = " ".join(f"{self.token(key)} = {self.value(value, 0, inline=True)};" for key, value in fields.items())
                        lines.append(f"\t\t{self.reference(uuid)} = {{{body} }};")
                    else:
                        lines.append(f"\t\t{self.reference(uuid)} = {self.value(fields, 2)};")
            lines.append(f"/* End {isa} section */")
        lines += ["\t};", f"\trootObject = {self.reference(root)};", "}", ""]
        return "\n".join(lines)

    def reference(self, uuid):
        return f"{uuid} /* {self.comments[uuid]} */"

    def token(self, text):
        if text in self.objects:
            return self.reference(text)
        return text if re.fullmatch(r"[A-Za-z0-9_./]+", text) else '"' + text.replace("\\", "\\\\").replace('"', '\\"') + '"'

    def value(self, value, depth, inline=False):
        indent = "\t" * depth
        if isinstance(value, dict):
            return "{\n" + "".join(f"{indent}\t{self.token(k)} = {self.value(v, depth + 1)};\n" for k, v in value.items()) + indent + "}"
        if isinstance(value, list):
            return "(\n" + "".join(f"{indent}\t{self.value(v, depth + 1)},\n" for v in value) + indent + ")"
        return self.token(str(value))


def build_project():
    project = Project()
    file_references = {}

    def add_file(path):
        relative = path.relative_to(ROOT).as_posix()
        file_references[relative] = project.add(
            "PBXFileReference", relative, path.name,
            lastKnownFileType=FILE_TYPES[path.suffix], path=path.name, sourceTree="<group>",
        )
        return file_references[relative]

    def add_group(folder):
        children = []
        entries = [entry for entry in folder.iterdir() if entry.suffix in FILE_TYPES or (entry.is_dir() and not entry.suffix and entry.name != "__pycache__")]
        for entry in sorted(entries, key=lambda entry: (entry.suffix != "", entry.name.lower())):
            children.append(add_file(entry) if entry.suffix else add_group(entry))
        relative = folder.relative_to(ROOT).as_posix()
        return project.add("PBXGroup", relative, folder.name, children=children, path=folder.name, sourceTree="<group>")

    def configurations(owner, common, debug=None, release=None):
        uuids = [
            project.add("XCBuildConfiguration", f"{owner}/{name}", name, buildSettings=dict(sorted({**common, **extra}.items())), name=name)
            for name, extra in (("Debug", debug or {}), ("Release", release or {}))
        ]
        return project.add(
            "XCConfigurationList", owner, f"Build configuration list for {owner}",
            buildConfigurations=uuids, defaultConfigurationIsVisible="0", defaultConfigurationName="Release",
        )

    def phase(isa, target, name, paths):
        files = [
            project.add("PBXBuildFile", f"{target}/{path}", f"{Path(path).name} in {name}", fileRef=file_references[path])
            for path in paths
        ]
        return project.add(isa, target, name, buildActionMask="2147483647", files=files, runOnlyForDeploymentPostprocessing="0")

    def paths_in(folder, suffix):
        return sorted(path for path in file_references if path.startswith(f"{folder}/") and path.endswith(suffix))

    groups = [add_group(ROOT / SHARED)]
    for app in APPS:
        groups += [add_group(ROOT / app["name"]), add_group(ROOT / app["tests"])]
        if "ui_tests" in app:
            groups.append(add_group(ROOT / app["ui_tests"]))
    groups += [add_group(ROOT / "Scripts"), add_file(ROOT / "README.md")]

    root = identifier("PBXProject/project")
    products, targets, attributes = [], [], {}

    def add_target(name, kind, extension, sources, resources, settings, dependencies=()):
        product = project.add(
            "PBXFileReference", f"product/{name}", f"{name}.{extension}",
            explicitFileType={"app": "wrapper.application", "xctest": "wrapper.cfbundle"}[extension],
            includeInIndex="0", path=f"{name}.{extension}", sourceTree="BUILT_PRODUCTS_DIR",
        )
        products.append(product)
        target = project.add(
            "PBXNativeTarget", name, name,
            buildConfigurationList=configurations(f'PBXNativeTarget "{name}"', settings),
            buildPhases=[
                phase("PBXSourcesBuildPhase", name, "Sources", sources),
                phase("PBXFrameworksBuildPhase", name, "Frameworks", []),
                phase("PBXResourcesBuildPhase", name, "Resources", resources),
            ],
            buildRules=[], dependencies=list(dependencies), name=name, productName=name,
            productReference=product, productType=f"com.apple.product-type.{kind}",
        )
        targets.append(target)
        attributes[target] = {"CreatedOnToolsVersion": "16.0"}
        return target

    for app in APPS:
        name, tests = app["name"], app["tests"]
        signing = {"CODE_SIGN_STYLE": "Automatic", "DEVELOPMENT_TEAM": ""}
        app_target = add_target(
            name, "application", "app",
            sources=paths_in(SHARED, ".swift") + paths_in(name, ".swift"),
            resources=paths_in(name, ".xcassets"),
            settings={
                **app["platform"], **signing,
                "ASSETCATALOG_COMPILER_APPICON_NAME": "AppIcon",
                "ENABLE_PREVIEWS": "YES",
                "GENERATE_INFOPLIST_FILE": "NO",
                "INFOPLIST_FILE": f"{name}/Info.plist",
                "LD_RUNPATH_SEARCH_PATHS": ["$(inherited)", "@executable_path/Frameworks"],
                "PRODUCT_BUNDLE_IDENTIFIER": f"com.electricrob.{name}",
                "PRODUCT_NAME": "$(TARGET_NAME)",
            },
        )
        proxy = project.add(
            "PBXContainerItemProxy", tests, "PBXContainerItemProxy",
            containerPortal=root, proxyType="1", remoteGlobalIDString=app_target, remoteInfo=name,
        )
        dependency = project.add("PBXTargetDependency", tests, "PBXTargetDependency", target=app_target, targetProxy=proxy)
        test_target = add_target(
            tests, "bundle.unit-test", "xctest",
            sources=paths_in(tests, ".swift"), resources=[], dependencies=[dependency],
            settings={
                **app["platform"], **signing,
                "BUNDLE_LOADER": "$(TEST_HOST)",
                "GENERATE_INFOPLIST_FILE": "YES",
                "PRODUCT_BUNDLE_IDENTIFIER": f"com.electricrob.{tests}",
                "PRODUCT_NAME": "$(TARGET_NAME)",
                "TEST_HOST": f"$(BUILT_PRODUCTS_DIR)/{name}.app/{name}",
            },
        )
        attributes[test_target]["TestTargetID"] = app_target
        if "ui_tests" in app:
            ui_tests = app["ui_tests"]
            ui_proxy = project.add(
                "PBXContainerItemProxy", ui_tests, "PBXContainerItemProxy",
                containerPortal=root, proxyType="1", remoteGlobalIDString=app_target, remoteInfo=name,
            )
            ui_dep = project.add("PBXTargetDependency", ui_tests, "PBXTargetDependency", target=app_target, targetProxy=ui_proxy)
            ui_target = add_target(
                ui_tests, "bundle.ui-testing", "xctest",
                sources=paths_in(ui_tests, ".swift"), resources=[], dependencies=[ui_dep],
                settings={
                    **app["platform"], **signing,
                    "GENERATE_INFOPLIST_FILE": "YES",
                    "PRODUCT_BUNDLE_IDENTIFIER": f"com.electricrob.{ui_tests}",
                    "PRODUCT_NAME": "$(TARGET_NAME)",
                    "TEST_TARGET_NAME": name,
                    "USES_XCTRUNNER": "YES",
                },
            )
            attributes[ui_target]["TestTargetID"] = app_target

    product_group = project.add("PBXGroup", "Products", "Products", children=products, name="Products", sourceTree="<group>")
    main_group = project.add("PBXGroup", "main", "Main", children=groups + [product_group], sourceTree="<group>")
    assert root == project.add(
        "PBXProject", "project", "Project object",
        attributes={"BuildIndependentTargetsInParallel": "1", "LastSwiftUpdateCheck": "1600", "LastUpgradeCheck": "1600", "TargetAttributes": attributes},
        buildConfigurationList=configurations(f'PBXProject "{PROJECT}"', COMMON, DEBUG, RELEASE),
        compatibilityVersion="Xcode 14.0", developmentRegion="en", hasScannedForEncodings="0", knownRegions=["en", "Base"],
        mainGroup=main_group, productRefGroup=product_group, projectDirPath="", projectRoot="", targets=targets,
    )
    return project.render(root)


def buildable(name, extension, indent):
    pad = " " * indent
    return (
        f'{pad}<BuildableReference\n{pad}   BuildableIdentifier = "primary"\n'
        f'{pad}   BlueprintIdentifier = "{identifier(f"PBXNativeTarget/{name}")}"\n'
        f'{pad}   BuildableName = "{name}.{extension}"\n{pad}   BlueprintName = "{name}"\n'
        f'{pad}   ReferencedContainer = "container:{PROJECT}.xcodeproj">\n{pad}</BuildableReference>'
    )


def build_scheme(app):
    name, tests = app["name"], app["tests"]
    ui_block = ""
    if "ui_tests" in app:
        ui_block = f"""
         <TestableReference
            skipped = "NO">
{buildable(app["ui_tests"], "xctest", 12)}
         </TestableReference>"""
    return f"""<?xml version="1.0" encoding="UTF-8"?>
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
{buildable(name, "app", 12)}
         </BuildActionEntry>
      </BuildActionEntries>
   </BuildAction>
   <TestAction
      buildConfiguration = "Debug"
      selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB"
      selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB"
      shouldUseLaunchSchemeArgsEnv = "YES">
      <MacroExpansion>
{buildable(name, "app", 9)}
      </MacroExpansion>
      <Testables>
         <TestableReference
            skipped = "NO">
{buildable(tests, "xctest", 12)}
         </TestableReference>{ui_block}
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
{buildable(name, "app", 9)}
      </BuildableProductRunnable>
   </LaunchAction>
   <ProfileAction
      buildConfiguration = "Release"
      shouldUseLaunchSchemeArgsEnv = "YES"
      savedToolIdentifier = ""
      useCustomWorkingDirectory = "NO"
      debugDocumentVersioning = "YES">
      <BuildableProductRunnable
         runnableDebuggingMode = "0">
{buildable(name, "app", 9)}
      </BuildableProductRunnable>
   </ProfileAction>
   <AnalyzeAction
      buildConfiguration = "Debug">
   </AnalyzeAction>
   <ArchiveAction
      buildConfiguration = "Release"
      revealArchiveInOrganizer = "YES">
   </ArchiveAction>
</Scheme>
"""


WORKSPACE = """<?xml version="1.0" encoding="UTF-8"?>
<Workspace
   version = "1.0">
   <FileRef
      location = "self:">
   </FileRef>
</Workspace>
"""


def write(path, text):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text)


def main():
    bundle = ROOT / f"{PROJECT}.xcodeproj"
    write(bundle / "project.pbxproj", build_project())
    write(bundle / "project.xcworkspace/contents.xcworkspacedata", WORKSPACE)
    for app in APPS:
        write(bundle / f"xcshareddata/xcschemes/{app['name']}.xcscheme", build_scheme(app))


if __name__ == "__main__":
    main()
