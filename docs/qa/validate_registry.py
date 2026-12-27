#!/usr/bin/env python3
"""Validate workflow-to-XCTest mapping; never infer pass from declarations."""
import argparse
import collections
import json
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
REGISTRY = ROOT / 'docs/qa/features.json'
MANDATORY = frozenset(('normal', 'error', 'cancel', 'recovery', 'visual'))
FEATURES = frozenset('workspace file_navigation recents_tags_volumes file_mutations file_delete system_status hardware_power space_scanner cleanup_uninstall startup_maintenance agent_hub clipboard_history clipboard_paste archive finder_integration pet_world widgets_quota shelf spotlight_search spotlight_commands preview diff_sync appearance_settings window_tiling native_dock spatial_dock spatial_activities index_guard platform_integration presence'.split())
PERF_REQUIRED = frozenset('workspace file_navigation recents_tags_volumes file_mutations file_delete system_status space_scanner cleanup_uninstall agent_hub clipboard_history clipboard_paste archive pet_world widgets_quota shelf spotlight_search spotlight_commands preview diff_sync appearance_settings window_tiling native_dock spatial_dock spatial_activities'.split())
LAYERS = {'U', 'I', 'N', 'E', 'P'}
STATES = {'missing', 'partial', 'mapped'}


def require(condition, message, errors):
    if not condition:
        errors.append(message)


def nonblank(value):
    return isinstance(value, str) and bool(value.strip())


def check_evidence(items, label, root, errors):
    if not isinstance(items, list):
        errors.append(f'{label}: evidence must be a list')
        return
    seen = set()
    for i, item in enumerate(items):
        where = f'{label}/{i}'
        if not isinstance(item, dict):
            errors.append(f'{where}: expected evidence object')
            continue
        ref, file, layer, execution = (item.get(k) for k in ('test','file','layer','execution'))
        if not isinstance(ref, str) or not re.fullmatch(r'[A-Za-z_]\w*\.test\w+', ref):
            errors.append(f'{where}: invalid qualified XCTest name'); continue
        require(ref not in seen, f'{where}: repeated test', errors)
        seen.add(ref)
        require(layer in LAYERS, f'{where}: invalid layer', errors)
        require(execution in ('default','opt-in'), f'{where}: invalid execution mode', errors)
        if not isinstance(file, str) or not re.fullmatch(r'Tests/RegressionTests/[A-Za-z_]\w*\.swift', file):
            errors.append(f'{where}: invalid test source path'); continue
        path = root / file
        if not path.is_file():
            errors.append(f'{where}: missing {file}'); continue
        source = path.read_text(encoding='utf-8')
        cls, method = ref.split('.')
        # Require real XCTestCase class and method in file (not mere string refs).
        # Swift files can declare test methods in extensions; class may be elsewhere.
        require(bool(re.search(r'(?m)^\s*(?:(?:final|public|internal|private|open)\s+)*class\s+'+re.escape(cls)+r'\s*:\s*XCTestCase\b',source)) or bool(re.search(r'(?m)^\s*extension\s+'+re.escape(cls)+r'\b',source)), f'{where}: missing XCTestCase {cls}', errors)
        require(bool(re.search(r'(?m)^\s*(?:(?:public|internal|private|final|override|nonisolated)\s+)*func\s+'+re.escape(method)+r'\s*\(',source)), f'{where}: missing test declaration {method}', errors)
        env=item.get('env')
        if execution == 'opt-in':
            require(isinstance(env,dict) and bool(env), f'{where}: opt-in must declare environment',errors)
            if isinstance(env,dict):
                for key,val in env.items():
                    require(isinstance(key,str) and key.startswith('FINDERX_') and isinstance(val,str) and bool(re.search(r'\b'+re.escape(key)+r'\b',source)), f'{where}: environment gate {key} missing in test file',errors)
        else:
            require(env is None,f'{where}: default execution cannot hide an opt-in environment',errors)


def check_harnesses(items, label, root, errors):
    """Separate non-XCTest environment-gated acceptance from scenario mappings."""
    if not isinstance(items,list):
        errors.append(f'{label}: harnesses must be a list')
        return
    seen=set()
    for item in items:
        if not isinstance(item,dict):
            errors.append(f'{label}: invalid harness object')
            continue
        ident=item.get('id')
        require(nonblank(ident) and ident not in seen,f'{label}: invalid/duplicate harness ID',errors)
        if isinstance(ident,str): seen.add(ident)
        require(item.get('status')=='environment-pending',f'{label}: harness cannot claim execution without audited receipt',errors)
        require(item.get('execution')=='opt-in' and nonblank(item.get('gap')),f'{label}: harness requires opt-in and explicit gap',errors)
        script=item.get('script')
        paths=(('script',r'Tests/NativeQA/[A-Za-z0-9_-]+\.sh'),('helper',r'Tests/NativeQA/[A-Za-z0-9_-]+\.swift'),('plan',r'docs/[A-Za-z0-9_-]+\.md'))
        for key,pattern in paths:
            path=item.get(key)
            require(isinstance(path,str) and bool(re.fullmatch(pattern,path)) and (root/path).is_file(),f'{label}: invalid or missing harness {key}',errors)
        env=item.get('env')
        require(isinstance(env,dict) and bool(env),f'{label}: harness requires environment gate',errors)
        if isinstance(env,dict) and isinstance(script,str) and re.fullmatch(paths[0][1],script) and (root/script).is_file():
            source=(root/script).read_text(encoding='utf-8')
            for key,value in env.items():
                require(isinstance(key,str) and key.startswith('FINDERX_') and nonblank(value) and key in source,f'{label}: harness gate missing from script',errors)


def validate(data, root=ROOT, previous=None):
    errors=[]
    if not isinstance(data,dict) or data.get('schema_version')!=1 or not isinstance(data.get('features'),list):
        return ['registry schema_version 1 and features array required']
    require(nonblank(data.get('baseline')), 'baseline required',errors)
    by_id={}
    for feature in data['features']:
        if not isinstance(feature,dict) or not nonblank(feature.get('id')):
            errors.append('feature ID missing'); continue
        ident=feature['id']; require(bool(re.fullmatch(r'[a-z][a-z0-9_]+',ident)),f'{ident}: invalid stable ID',errors)
        require(ident not in by_id,f'{ident}: duplicate feature',errors); by_id[ident]=feature
        for field in ('feature','entry'):
            require(nonblank(feature.get(field)),f'{ident}: missing {field}',errors)
        require(feature.get('priority') in ('P0','P1','P2'),f'{ident}: bad priority',errors)
        acceptance=feature.get('entry_acceptance')
        if not isinstance(acceptance,dict): errors.append(f'{ident}: missing entry acceptance')
        else:
            require(acceptance.get('status') in ('unverified','fixture-only'),f'{ident}: entry acceptance cannot claim signed-app verification without separate audited receipt',errors)
            require(nonblank(acceptance.get('gap')),f'{ident}: entry acceptance gap required',errors)
            check_evidence(acceptance.get('evidence'),f'{ident}/entry_acceptance',root,errors)
            check_harnesses(acceptance.get('harnesses',[]),f'{ident}/entry_acceptance',root,errors)
            if ident=='platform_integration':
                require(any(isinstance(h,dict) and h.get('id')=='app.lifecycle.signed-smoke' for h in (acceptance.get('harnesses',[]) if isinstance(acceptance.get('harnesses',[]),list) else [])),f'{ident}: signed-app smoke harness required',errors)
            if acceptance.get('status')=='fixture-only':
                require(any(e.get('layer') in ('N','E') for e in acceptance.get('evidence',[]) if isinstance(e,dict)),f'{ident}: fixture-only requires native evidence',errors)
        scenarios=feature.get('scenarios')
        if not isinstance(scenarios,dict): errors.append(f'{ident}: scenarios object required'); continue
        required=MANDATORY | ({'performance'} if ident in PERF_REQUIRED else set())
        require(required.issubset(scenarios),f'{ident}: missing scenario keys {sorted(required-set(scenarios))}',errors)
        for kind, scenario in scenarios.items():
            label=f'{ident}/{kind}'
            if not isinstance(scenario,dict): errors.append(f'{label}: scenario object required'); continue
            require(nonblank(scenario.get('target')),f'{label}: concrete expected behavior required',errors)
            state=scenario.get('status'); require(state in STATES,f'{label}: invalid status (not a test pass)',errors)
            items=scenario.get('evidence'); check_evidence(items,label,root,errors)
            if isinstance(items,list):
                require(bool(items)==(state in ('partial','mapped')),f'{label}: status/evidence inconsistent',errors)
            if state in ('missing','partial'):
                require(nonblank(scenario.get('gap')),f'{label}: known gap must stay visible',errors)
            if state=='mapped':
                require(nonblank(scenario.get('assertion')),f'{label}: mapped requires audited assertion text',errors)
                require(not scenario.get('gap'),f'{label}: mapped cannot hide open gap',errors)
    require(FEATURES.issubset(by_id),f'missing baseline IDs: {sorted(FEATURES-set(by_id))}',errors)
    if previous:
        for old in previous.get('features',[]):
            ident=old['id']
            if ident not in by_id: errors.append(f'{ident}: removed existing stable ID'); continue
            new=by_id[ident].get('scenarios',{})
            for kind, scenario in old.get('scenarios',{}).items():
                if kind not in new: errors.append(f'{ident}/{kind}: removed existing scenario'); continue
                rank={'missing':0,'partial':1,'mapped':2}
                old_refs={e['test'] for e in scenario.get('evidence',[]) if isinstance(e,dict) and 'test' in e}
                new_refs={e['test'] for e in new[kind].get('evidence',[]) if isinstance(e,dict) and 'test' in e}
                if (rank.get(new[kind].get('status'),-1)<rank.get(scenario.get('status'),0) or not old_refs.issubset(new_refs)) and not nonblank(new[kind].get('regression_reason')):
                    errors.append(f'{ident}/{kind}: mapping/evidence regressed without explicit reason')
    return errors


def summarize(data):
    statuses=collections.Counter(s['status'] for f in data['features'] for s in f['scenarios'].values())
    types=collections.Counter(e['layer'] for f in data['features'] for s in f['scenarios'].values() for e in s['evidence'])
    print(f"{len(data['features'])} feature workflows; {sum(statuses.values())} scenarios: "+', '.join(f'{k}={statuses[k]}' for k in sorted(STATES)))
    print('Evidence references (not passes; may repeat a test): '+', '.join(f'{k}={v}' for k,v in sorted(types.items())))
    print('Full signed-app entry acceptance is not inferred from this registry. Known gaps:')
    for f in data['features']:
        missing=[k for k,s in f['scenarios'].items() if s['status']=='missing']
        if missing: print(f"  {f['priority']} {f['id']}: {', '.join(missing)}")


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--base-ref',help='Git revision to check previous stable IDs/scenarios')
    args=parser.parse_args(); data=json.loads(REGISTRY.read_text(encoding='utf-8'))
    old=None
    if args.base_ref:
        # A pre-registry commit legitimately has no previous file, invalid refs never pass.
        subprocess.run(['git','rev-parse','--verify',args.base_ref+'^{commit}'],cwd=ROOT,check=True,stdout=subprocess.DEVNULL)
        exists=subprocess.run(['git','cat-file','-e',args.base_ref+':docs/qa/features.json'],cwd=ROOT,stderr=subprocess.DEVNULL).returncode==0
        if exists: old=json.loads(subprocess.check_output(['git','show',args.base_ref+':docs/qa/features.json'],cwd=ROOT))
    failures=validate(data,previous=old)
    if failures:
        for failure in failures: print('ERROR:',failure,file=sys.stderr)
        return 1
    summarize(data); return 0

if __name__=='__main__': sys.exit(main())
