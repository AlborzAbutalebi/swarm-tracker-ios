#!/usr/bin/env python3
"""Portable fixture, project, and Swift syntax validation (not an iOS build)."""
from copy import deepcopy
from pathlib import Path
from xml.etree import ElementTree as ET
from hashlib import sha256
import json, sys

from jsonschema import Draft202012Validator
from openstep_parser import OpenStepDecoder
from tree_sitter import Language, Parser
import tree_sitter_swift

root = Path(__file__).resolve().parents[1]
schema = json.loads((root/'Examples/swarm-snapshot.schema.json').read_text())
resolver = Draft202012Validator(schema, format_checker=Draft202012Validator.FORMAT_CHECKER)
sample = json.loads((root/'Examples/SampleSwarm.json').read_text())

def validate(value):
    resolver.validate(value)
    ids = set()
    def walk(v):
        if isinstance(v, list):
            for entry in v: walk(entry)
        if isinstance(v, dict):
            if 'id' in v:
                assert v['id'] not in ids, f'Duplicate ID: {v["id"]}'
                ids.add(v['id'])
            for entries in v.values(): walk(entries)
    walk(value)

validate(sample)
assert sample['origin'] == 'sample'
assert set(a['kind'] for w in sample['swarms'][0]['workers'] for m in w['milestones'] for a in m['artifacts']) == {'image','video','pdf'}
for fixture in sys.argv[1:]:
    value = json.loads(Path(fixture).read_text())
    validate(value)
    assert value['origin'] == 'dot'
    print(f'Dot snapshot validates: {Path(fixture).name}')

large = deepcopy(sample)
template = large['swarms'][0]['workers'][0]
large['swarms'][0]['workers'] = [dict(template,id=f'load-{i}',milestones=[]) for i in range(200)]
validate(large)
print('Sample schema and 200-worker fixture: pass')

plist = root/'SwarmTracker.xcodeproj'/'project.pbxproj'
with plist.open() as f:
    document = OpenStepDecoder.ParseFromFile(f)
objects = document['objects']
proj = objects[document['rootObject']]
assert proj['isa'] == 'PBXProject'
target = objects[proj['targets'][0]]
assert target['productType'] == 'com.apple.product-type.application'
def referenced(key):
    return objects[objects[key]['fileRef']]['path']
sources = set()
resources = set()
for key in target['buildPhases']:
    phase = objects[key]
    if phase['isa'] == 'PBXSourcesBuildPhase': sources |= set(map(referenced,phase['files']))
    if phase['isa'] == 'PBXResourcesBuildPhase': resources |= set(map(referenced,phase['files']))
swift_files = list(root.glob('App/*.swift'))+list(root.glob('Core/*.swift'))
assert sources == {f.name for f in swift_files}
required = {'Assets.xcassets','SampleSwarm.json','DemoPreview.png','DemoReport.pdf','DemoAnimation.mp4'}
assert resources == required
assert (root/'App'/'Assets.xcassets').is_dir()
assert all((root/'Examples'/f).is_file() for f in required-{'Assets.xcassets'})
scheme=ET.parse(root/'SwarmTracker.xcodeproj'/'xcshareddata'/'xcschemes'/'SwarmTracker.xcscheme')
assert all(ref.attrib['BlueprintIdentifier'] == proj['targets'][0] for ref in scheme.findall('.//BuildableReference'))
print(f'Xcode project references and shared scheme: pass ({len(sources)} Swift sources, {len(resources)} resources)')

parser=Parser(Language(tree_sitter_swift.language()))
for f in swift_files + list(root.glob('Tests/*.swift')) + [root/'Package.swift']:
    tree = parser.parse(f.read_bytes())
    if tree.root_node.has_error:
        def errors(node):
            if node.type=='ERROR' or node.is_missing: yield (node.type,node.start_point,node.text)
            for child in node.children:
                if child.has_error or child.is_missing: yield from errors(child)
        raise SystemExit(f'{f.name}: {list(errors(tree.root_node))}')
print('Swift syntax trees: all parsed without errors')
