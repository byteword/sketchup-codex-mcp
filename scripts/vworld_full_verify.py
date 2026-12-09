"""Verify a completed run and retain partial relative measurements in labels.

Never creates/replays masses. Durable text-edit receipts prevent blind retry.
"""
import argparse,collections,csv,json,sys
from pathlib import Path
sys.path.insert(0,str(Path(__file__).resolve().parent))
from vworld_full_block import Session,load,write
from vworld_approximate import supplement_relative
from vworld_full_apply import label,batches

def run(args,session=None):
    out=Path(args.output);done=load(out/'completed.json')
    report=load(out/'decisions.json');capture=load(out/'relative-samples.json')
    if capture['model']!=done['ids']:raise ValueError('Sample identity mismatch')
    report=supplement_relative(report,capture);ds=report['decisions']
    texts=load(out/'created-texts.json');by_path={'/'.join(d['path']):d for d in ds}
    created=[d for d in ds if d['status']=='create'];skipped=[d for d in ds if d['status']=='skipped']
    assert len(created)==done['masses'] and len(skipped)==done['texts']
    sections=[]
    for p in sorted(out.glob('apply-*.json')):
        result=load(p)
        assert result['undoable'] and not result['dry_run'] and not result['verify_only']
        for plan in result['plans']:sections.extend(plan['sections'])
    assert len(sections)==len(created) and all(s['solid'] for s in sections)
    assert len(set(s['persistent_id'] for s in sections))==len(created)
    ordered=[d for _,items in batches(ds) for d in items]
    entity_ids={'/'.join(d['path']):s['persistent_id'] for d,s in zip(ordered,sections)}
    text_ids={'/'.join(t['path']):t['id'] for t in texts}
    owns_session=session is None
    if owns_session:session=Session(Path(args.probe)/'SketchUpMcp.exe',out)
    try:
        if session.ids!=done['ids']:raise ValueError('Model changed')
        roots=session.children([]);root=session.info([done['root_id']])
        expected_min=[min(p[i] for d in created for p in d['ring_mm']) for i in range(3)]
        expected_max=[max(p[i]+(d['height_mm'] if i==2 else 0) for d in created for p in d['ring_mm']) for i in range(3)]
        assert all(abs(root['model_bounds']['min'][i]-expected_min[i])<.1 and abs(root['model_bounds']['max'][i]-expected_max[i])<.1 for i in range(3))
        source=load(out/'source.json');source_info=session.info(source['path'])
        assert source_info['model_bounds']==source['bounds']
        assert len(session.children(source['path']))==len(load(out/'scan-audit.json'))
        assert all(next(r for r in roots if r['persistent_id']==pid)['hidden'] for pid in done['hidden_previous_groups'])
        updates=[]
        for t in texts:
            d=by_path['/'.join(t['path'])];new=label(d)
            if new!=t['text']:updates.append((t,new))
        prepare_only=getattr(args,'prepare_only',False)
        if prepare_only:write(out/'label-update-plan.json',[dict(id=t['id'],old_text=t['text'],text=new) for t,new in updates])
        for offset in range(0,0 if prepare_only else len(updates),32):
            base=out/('label-update-%03d'%(offset//32))
            if Path(str(base)+'-request.json').exists():raise RuntimeError('Inspect existing label command outcome; never replay')
            session.root();current=session.tool('get_instance',session_id=session.ids['session_id'])['state']
            if current['model_id']!=session.ids['model_id'] or current['authority']!='mcp':raise ValueError('Model/permission changed')
            subset=updates[offset:offset+32]
            steps=[dict(method='edit_annotation',arguments=dict(action='text',options=dict(entity_id=t['id'],text=new))) for t,new in subset]
            request=dict(session.ids,command_id=current['next_command_id'],expected_context=[],steps=steps)
            write(str(base)+'-request.json',request)
            result=session.tool('run_batch',**request);write(str(base)+'-result.json',result)
            if result.get('ok') is False:raise RuntimeError('Inspect label update failure')
            for t,new in subset:t['text']=new
            write(out/'created-texts.json',texts)
        write(out/'decisions.json',report)
        with (out/'building-results.csv').open('w',encoding='utf-8-sig',newline='') as f:
            w=csv.writer(f);w.writerow(['source_path','created_mass_id','text_id','status','reason','height_m','height_method','raw_hg','relative_candidate_m','relative_status','relative_valid_samples','relative_spread_m','match_quality'])
            for d in ds:
                path='/'.join(d['path'])
                w.writerow([path,entity_ids.get(path,''),text_ids.get(path,'')]+[d.get(k,'') for k in ['status','reason','height_m','height_method','raw_hg','relative_height_m','relative_status','relative_valid_samples','relative_spread_m','match_quality']])
        validation=dict(root=root,categories=session.children([done['root_id']]),source_bounds_unchanged=True,source_child_count=len(load(out/'scan-audit.json')),solids_verified=len(sections),total_footprints=len(ds),labels=len(texts),labels_updated=0 if prepare_only else len(updates),pending_label_updates=len(updates) if prepare_only else 0,counts=dict(collections.Counter(d['height_method'] if d['status']=='create' else d['reason'] for d in ds)),relative_skipped=dict(collections.Counter(d.get('relative_status',d['reason']) for d in skipped)),model_after=session.root())
        write(out/'verified.json',validation)
        print(json.dumps({k:validation[k] for k in ['solids_verified','total_footprints','labels','labels_updated','counts','relative_skipped']},ensure_ascii=False),flush=True)
    finally:
        if owns_session:session.c.close()

if __name__=='__main__':
    p=argparse.ArgumentParser();p.add_argument('--probe',required=True);p.add_argument('--output',required=True);p.add_argument('--prepare-only',action='store_true');run(p.parse_args())
