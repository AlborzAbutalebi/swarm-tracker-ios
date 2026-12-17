#!/usr/bin/env python3
"""Generate an isolated iOS QA project, without copying signing settings, local data or the live feed."""
import argparse, shutil, subprocess, sys
from pathlib import Path
from xml.etree import ElementTree as ET

def main():
    a=argparse.ArgumentParser(description=__doc__); a.add_argument("destination",type=Path); out=a.parse_args().destination
    if out.exists(): raise SystemExit("Use a fresh destination")
    out.mkdir(parents=True)
    src=Path(__file__).resolve().parents[1]
    for name in ["App","Core","Examples","Verification"]:
        shutil.copytree(src/name,out/name,ignore=shutil.ignore_patterns("*.DS_Store","__pycache__"))
    (out/"Tools").mkdir()
    shutil.copy(src/"Tools/generate_project.py",out/"Tools/generate_project.py")
    subprocess.run([sys.executable,str(out/"Tools/generate_project.py")],check=True)
    import hashlib
    def key(s): return hashlib.sha256(s.encode()).hexdigest()[:24].upper()
    project=out/"SwarmTracker.xcodeproj"; pbx=project/"project.pbxproj"; t=pbx.read_text()
    nodes=[]
    def add(n,body): nodes.append(key(n)+" = { "+body+" };"); return key(n)
    tests=[]
    for name,file,uitest in [("DeviceMediaTests","DeviceMediaTests.swift",False),("GalleryUITests","GalleryUITests.swift",True)]:
        target=key(name); testproduct=add(name+" product",f'isa = PBXFileReference; explicitFileType = wrapper.cfbundle; path = {name}.xctest; sourceTree = BUILT_PRODUCTS_DIR;')
        ss=add(file, f'isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = "Verification/{file}"; sourceTree = SOURCE_ROOT;')
        bf=add(file+" build", f"isa = PBXBuildFile; fileRef = {ss};")
        phase=add(name+" phase",f"isa = PBXSourcesBuildPhase; buildActionMask = 2147483647; files = ({bf},); runOnlyForDeploymentPostprocessing = 0;")
        proxy=add(name+" proxy",f"isa = PBXContainerItemProxy; containerPortal = {key('project')}; proxyType = 1; remoteGlobalIDString = {key('target')}; remoteInfo = SwarmTracker;")
        dep=add(name+" dep",f"isa = PBXTargetDependency; target = {key('target')}; targetProxy = {proxy};")
        configs=[]
        for mode in ["Debug","Release"]:
            extra="TEST_TARGET_NAME = SwarmTracker;" if uitest else 'TEST_HOST = "$(BUILT_PRODUCTS_DIR)/SwarmTracker.app/SwarmTracker"; BUNDLE_LOADER = "$(TEST_HOST)";'
            configs.append(add(name+mode,f'isa = XCBuildConfiguration; buildSettings = {{ GENERATE_INFOPLIST_FILE = YES; PRODUCT_NAME = {name}; PRODUCT_BUNDLE_IDENTIFIER = com.example.tracker.qa.{name}; SWIFT_VERSION = 5.0; IPHONEOS_DEPLOYMENT_TARGET = 17.0; TARGETED_DEVICE_FAMILY = "1,2"; {extra} }}; name = {mode};'))
        conf=add(name+" config","isa = XCConfigurationList; buildConfigurations = ("+",".join(configs)+",); defaultConfigurationIsVisible = 0; defaultConfigurationName = Release;")
        kind="ui-testing" if uitest else "unit-test"
        add(name,f'isa = PBXNativeTarget; buildConfigurationList = {conf}; buildPhases = ({phase},); buildRules = (); dependencies = ({dep},); name = {name}; productName = {name}; productReference = {testproduct}; productType = "com.apple.product-type.bundle.{kind}";')
        tests.append((target,name))
    t=t.replace("objects = {","objects = {\n"+"\n".join(nodes),1)
    t=t.replace("targets = ("+key("target")+",)","targets = ("+key("target")+","+",".join(x[0] for x in tests)+",)")
    pbx.write_text(t)
    scheme=project/"xcshareddata/xcschemes/SwarmTracker.xcscheme"; tree=ET.parse(scheme); r=tree.getroot()
    test=r.find("TestAction"); test.set("shouldUseLaunchSchemeArgsEnv","YES")
    ts=ET.SubElement(test,"Testables")
    for k,name in tests:
        attrs=dict(BuildableIdentifier="primary",BlueprintIdentifier=k,BuildableName=name+".xctest",BlueprintName=name,ReferencedContainer="container:SwarmTracker.xcodeproj")
        ET.SubElement(ET.SubElement(ts,"TestableReference",skipped="NO"),"BuildableReference",**attrs)
        entries=r.find("./BuildAction/BuildActionEntries")
        ET.SubElement(ET.SubElement(entries,"BuildActionEntry",buildForTesting="YES",buildForRunning="NO",buildForProfiling="NO",buildForArchiving="NO",buildForAnalyzing="NO"),"BuildableReference",**attrs)
    tree.write(scheme,encoding="UTF-8",xml_declaration=True)

if __name__=="__main__": main()
