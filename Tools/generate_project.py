#!/usr/bin/env python3
"""Generate the committed dependency-free Xcode project with stable object IDs."""
from pathlib import Path
from hashlib import sha256
from xml.etree import ElementTree as ET

root = Path(__file__).resolve().parent.parent
project = root / "SwarmTracker.xcodeproj"

def ident(name):
    return sha256(name.encode()).hexdigest()[:24].upper()

def quoted(value):
    return '"' + str(value).replace('"','\\"') + '"'

def ref(name):
    return ident(name)

lines = ['// !$*UTF8*$!', '{', 'archiveVersion = 1;', 'classes = {};', 'objectVersion = 56;', 'objects = {']

def obj(name, kind, fields):
    body = ' '.join(f'{k} = {v};' for k,v in fields.items())
    lines.append(f'{ident(name)} = {{ isa = {kind}; {body} }};')

def array(names):
    return '(' + ', '.join(ident(n) for n in names) + (',' if names else '') + ')'

app = ['SwarmTrackerApp.swift','TrackerStore.swift','DashboardView.swift','ArtifactPreviewView.swift','FeedSettingsView.swift']
core = ['SwarmModels.swift']
resources = {'SampleSwarm.json':'text.json','DemoPreview.png':'image.png','DemoReport.pdf':'image.pdf','DemoAnimation.mp4':'file','Assets.xcassets':'folder.assetcatalog'}
for file in app + core + list(resources):
    obj('ref '+file,'PBXFileReference',dict(lastKnownFileType=resources.get(file,'sourcecode.swift'),path=quoted(file),sourceTree=quoted('<group>')))
    obj('build '+file,'PBXBuildFile',dict(fileRef=ref('ref '+file)))
obj('product','PBXFileReference',dict(explicitFileType='wrapper.application',includeInIndex='0',path='SwarmTracker.app',sourceTree='BUILT_PRODUCTS_DIR'))
obj('main','PBXGroup',dict(children=array(['app','core','examples','products']),sourceTree=quoted('<group>')))
for name,path,members in [
    ('app','App',app+['Assets.xcassets']),('core','Core',core),
    ('examples','Examples',[f for f in resources if f!='Assets.xcassets'])
]:
    obj(name,'PBXGroup',dict(children=array(['ref '+f for f in members]),path=path,sourceTree=quoted('<group>')))
obj('products','PBXGroup',dict(children=array(['product']),name='Products',sourceTree=quoted('<group>')))
for name,kind,files in [('sourcePhase','PBXSourcesBuildPhase',app+core),('resourcesPhase','PBXResourcesBuildPhase',list(resources)),('frameworks','PBXFrameworksBuildPhase',[])]:
    obj(name,kind,dict(buildActionMask='2147483647',files=array(['build '+f for f in files]),runOnlyForDeploymentPostprocessing='0'))
obj('target','PBXNativeTarget',dict(buildConfigurationList=ref('tc'),buildPhases=array(['sourcePhase','frameworks','resourcesPhase']),
    buildRules='()',dependencies='()',name='SwarmTracker',productName='SwarmTracker',productReference=ref('product'),
    productType=quoted('com.apple.product-type.application')))
obj('project','PBXProject',dict(attributes='{ BuildIndependentTargetsInParallel = YES; LastSwiftUpdateCheck = 1500; LastUpgradeCheck = 1500; }',
    buildConfigurationList=ref('pc'),compatibilityVersion=quoted('Xcode 14.0'),developmentRegion='en',hasScannedForEncodings='0',
    knownRegions='(en, Base,)',mainGroup=ref('main'),productRefGroup=ref('products'),projectDirPath='""',projectRoot='""',targets=array(['target'])))
base = dict(ALWAYS_SEARCH_USER_PATHS='NO',CLANG_ENABLE_MODULES='YES',SDKROOT='iphoneos',IPHONEOS_DEPLOYMENT_TARGET='17.0',
    SWIFT_VERSION='5.0',SUPPORTED_PLATFORMS=quoted('iphoneos iphonesimulator'))
target = dict(ASSETCATALOG_COMPILER_APPICON_NAME='AppIcon',CODE_SIGN_STYLE='Automatic',CURRENT_PROJECT_VERSION='1',
    GENERATE_INFOPLIST_FILE='YES',INFOPLIST_KEY_CFBundleDisplayName=quoted('Swarm Tracker'),INFOPLIST_KEY_LSApplicationCategoryType=quoted('public.app-category.productivity'),INFOPLIST_KEY_UILaunchScreen_Generation='YES',
    INFOPLIST_KEY_UIApplicationSceneManifest_Generation='YES',MARKETING_VERSION='1.0',PRODUCT_BUNDLE_IDENTIFIER='com.example.SwarmTracker',
    PRODUCT_NAME=quoted('$(TARGET_NAME)'),SUPPORTS_MACCATALYST='NO',TARGETED_DEVICE_FAMILY=quoted('1,2'))
for mode in ['Debug','Release']:
    p = base | ({'SWIFT_OPTIMIZATION_LEVEL':quoted('-Onone'),'ENABLE_TESTABILITY':'YES'} if mode=='Debug' else {'SWIFT_COMPILATION_MODE':'wholemodule'})
    for key,v in [('p',p),('t',target)]:
        obj(key+mode,'XCBuildConfiguration',dict(buildSettings='{ '+' '.join(f'{k} = {x};' for k,x in v.items())+' }',name=mode))
for key in ['p','t']:
    obj(key+'c','XCConfigurationList',dict(buildConfigurations=array([key+'Debug',key+'Release']),defaultConfigurationIsVisible='0',defaultConfigurationName='Release'))
lines += ['};','rootObject = '+ref('project')+';','}']
project.mkdir(exist_ok=True)
(project/'project.pbxproj').write_text('\n'.join(lines)+'\n')
scheme = ET.Element('Scheme', LastUpgradeVersion='1500', version='1.7')
build = ET.SubElement(scheme,'BuildAction',parallelizeBuildables='YES',buildImplicitDependencies='YES')
entry = ET.SubElement(ET.SubElement(build,'BuildActionEntries'),'BuildActionEntry',**{f'buildFor{x}':'YES' for x in ('Testing','Running','Profiling','Archiving','Analyzing')})
attrs = dict(BuildableIdentifier='primary',BlueprintIdentifier=ref('target'),BuildableName='SwarmTracker.app',BlueprintName='SwarmTracker',ReferencedContainer='container:SwarmTracker.xcodeproj')
ET.SubElement(entry,'BuildableReference',**attrs)
ET.SubElement(scheme,'TestAction',buildConfiguration='Debug')
launch=ET.SubElement(scheme,'LaunchAction',buildConfiguration='Debug',selectedDebuggerIdentifier='Xcode.DebuggerFoundation.Debugger.LLDB',selectedLauncherIdentifier='Xcode.DebuggerFoundation.Launcher.LLDB',launchStyle='0',useCustomWorkingDirectory='NO',ignoresPersistentStateOnLaunch='NO',debugDocumentVersioning='YES',allowLocationSimulation='YES')
ET.SubElement(ET.SubElement(launch,'BuildableProductRunnable',runnableDebuggingMode='0'),'BuildableReference',**attrs)
ET.SubElement(scheme,'AnalyzeAction',buildConfiguration='Debug')
ET.SubElement(scheme,'ArchiveAction',buildConfiguration='Release',revealArchiveInOrganizer='YES')
ET.indent(scheme)
(project/'xcshareddata'/'xcschemes').mkdir(parents=True,exist_ok=True)
ET.ElementTree(scheme).write(project/'xcshareddata'/'xcschemes'/'SwarmTracker.xcscheme',encoding='UTF-8',xml_declaration=True)
