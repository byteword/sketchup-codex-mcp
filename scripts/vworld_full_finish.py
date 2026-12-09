"""Finish an audited run stopped after masses and during annotation receipts.

No mass replay. Reject grouping/unknown outcomes; inspect those manually first.
"""
import argparse,collections,sys
from pathlib import Path
sys.path.insert(0,str(Path(__file__).resolve().parent))
from vworld_full_block import Session,load,write
from vworld_full_apply import batches,label
from vworld_approximate import supplement_relative

def run(args):
    out=Path(args.output)
    if (out/'completed.json').exists() or list(out.glob('finish-*-request.json')):raise ValueError('Inspect prior finishing receipts; never replay')
    report=load(out/'decisions.json');ds=report['decisions'];made=load(out/'created-masses.json')
    assert sum(m['count'] for m in made)==sum(d['status']=='create' for d in ds)
    assert len(made)==len(batches(ds))==len(list(out.glob('apply-*.json')))
    skipped=[d for d in ds if d['status']=='skipped'];texts=[]
    for request_path in sorted(out.glob('mutation-*-request.json')):
        request=load(request_path);r=load(str(request_path).replace('-request.json','-result.json'))
        assert r.get('ok') is not False
        if request['method']=='run_batch':
            assert r['status']=='command_completed' and r['result']['state']=='completed'
            steps=request['arguments']['steps'];results=r['result']['data']['results']
            assert len(steps)==len(results)
            for step,result in zip(steps,results):
                assert step['method']=='annotation' and len(result['created_ids'])==1
                d=skipped[len(texts)];opt=step['arguments']['options']
                assert opt['point_mm']==d['point_mm']
                texts.append(dict(id=result['created_ids'][0],path=d['path'],text=opt['text'],point_mm=d['point_mm']))
        elif request['method'] not in ('library_run','manage_resource'):
            raise ValueError('Unexpected mutation phase; inspect manually')
    session=Session(Path(args.probe)/'SketchUpMcp.exe',out);number=0
    def mutation(method,**kw):
        nonlocal number
        session.root();state=session.tool('get_instance',session_id=session.ids['session_id'])['state']
        if state['model_id']!=session.ids['model_id'] or state['authority']!='mcp':raise ValueError('Model/permission changed')
        number+=1;base=out/('finish-%03d'%number)
        request=dict(session.ids,command_id=state['next_command_id'],expected_context=[],**kw)
        write(str(base)+'-request.json',dict(method=method,arguments=request))
        r=session.tool(method,**request);write(str(base)+'-result.json',r)
        if r.get('ok') is False or r.get('status')!='command_completed':raise RuntimeError('Inspect command outcome before continuing')
        return r['result']['data']
    try:
        if session.ids!=load(out/'source.json')['ids']:raise ValueError('Model session changed')
        root_ids={r['persistent_id'] for r in session.children([])}
        assert all(m['id'] in root_ids for m in made)
        write(out/'created-texts.json',texts)
        for offset in range(len(texts),len(skipped),32):
            subset=skipped[offset:offset+32]
            r=mutation('run_batch',steps=[dict(method='annotation',arguments=dict(kind='text',name='VWorld_미생성',options=dict(text=label(d),point_mm=d['point_mm'],offset_mm=[1500,1500,2500]))) for d in subset])
            ids=[pid for step in r['results'] for pid in step['created_ids']];assert len(ids)==len(subset)
            texts.extend(dict(id=pid,path=d['path'],text=label(d),point_mm=d['point_mm']) for pid,d in zip(ids,subset));write(out/'created-texts.json',texts)
            print('Labels',len(texts),'/',len(skipped),flush=True)
        def group(ids,name):
            while len(ids)>25:
                parents=[]
                for i in range(0,len(ids),25):
                    chunk=ids[i:i+25]
                    parents.append(chunk[0] if len(chunk)==1 else mutation('group_entities',entity_ids=chunk)['created'][0]['persistent_id'])
                ids=parents
            pid=ids[0] if len(ids)==1 else mutation('group_entities',entity_ids=ids)['created'][0]['persistent_id']
            mutation('update_entity_properties',entity_ids=[pid],properties=dict(name=name));return pid
        categories=[group([m['id'] for m in made if m['kind']==kind],name) for kind,name in [('hg','VWorld_API높이'),('estimated','VWorld_시설물상대높이_보완')] if any(m['kind']==kind for m in made)]
        root=group(categories,'VWorld_3Dblock전체_'+str(sum(m['count'] for m in made))+'동_20261031')
        old=[r['persistent_id'] for r in session.children([]) if r['name']=='VWorld_SITE50m_건물매스_18동']
        if old:mutation('update_entity_properties',entity_ids=old,properties=dict(hidden=True))
        counts=dict(collections.Counter(d['height_method'] if d['status']=='create' else d['reason'] for d in ds))
        write(out/'completed.json',dict(root_id=root,masses=sum(m['count'] for m in made),texts=len(texts),counts=counts,hidden_previous_groups=old,ids=session.ids,model_after=session.root()))
        from vworld_full_verify import run as verify
        verify(args,session=session)
        mutation('set_view',preset='isometric')
        mutation('zoom',scope='entities',entity_ids=[root])
        image=mutation('export_view',path=str((out/'model-overview.png').resolve()),width=1600,height=1000)
        write(out/'view-export.json',image)
        print('Completed',root,'masses',sum(m['count'] for m in made),'texts',len(texts),flush=True)
    finally:session.c.close()

if __name__=='__main__':
    p=argparse.ArgumentParser();p.add_argument('--probe',required=True);p.add_argument('--output',required=True);run(p.parse_args())
