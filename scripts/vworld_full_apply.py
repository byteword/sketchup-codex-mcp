"""Plan/apply saved full-block decisions using existing bounded native tools.

Never resume automatically after a submitted mutation. Durable request/result
files are the recovery record; every model command gets fresh state/context.
"""
import argparse,collections,json,sys,uuid,time
from pathlib import Path
sys.path.insert(0,str(Path(__file__).resolve().parent))
from vworld_full_block import Session,load,write
from vworld_approximate import match_all,supplement_relative

REASONS={'no_corresponding_building':'대응 건물 없음','outline_mismatch':'윤곽 불일치','ambiguous_candidates':'후보 건물 중복/불확실','height_and_floors_unavailable':'hg 없음·상대높이 미확보','outline_has_holes':'중정/구멍 윤곽','outline_vertex_limit':'윤곽 꼭짓점 한도','outline_not_horizontal':'비수평 윤곽','invalid_outline':'윤곽 형상 오류'}
def label(d):
    value='높이 미확인'
    if d.get('height_m'):
        prefix='후보 ' if d['reason'] in ('outline_mismatch','ambiguous_candidates') else ''
        kind='조회' if d['height_method']=='hg' else '시설물 상대'
        value=prefix+kind+' 높이 '+str(round(d['height_m'],2))+'m'
    elif d.get('raw_hg')==0:value='높이 미확인 (API hg=0)'
    if d.get('relative_height_m') and d.get('relative_status')!='accepted':value+='\n상대고도 후보 '+str(d['relative_height_m'])+'m (편차 '+str(d['relative_spread_m'])+'m)'
    reason=REASONS.get(d['reason'],d['reason'])
    if d.get('relative_status')=='unstable_surface_samples':reason+=' / 상대고도 편차 큼'
    elif d.get('relative_status')=='insufficient_surface_samples':reason+=' / 유효 표본 부족'
    return '미생성 #'+d['path'][-1]+'\n'+reason+'\n'+value

def batches(decisions):
    # One parent snapshot avoids repeated large inputs in the bounded JS worker.
    result=[]
    for kind in ('hg','estimated'):
        pool=[d for d in decisions if d['status']=='create' and (d['height_method']=='hg')==(kind=='hg')]
        batch=[];parents=[];vertices=0
        for d in pool:
            parent=d['path'][:-1];n=len(d['ring_mm'])
            if batch and (len(batch)>=15 or parent not in parents or vertices+n>120):
                result.append((kind,batch));batch=[];parents=[];vertices=0
            batch.append(d);vertices+=n
            if parent not in parents:parents.append(parent)
        if batch:result.append((kind,batch))
    return result

def run(args):
    out=Path(args.output);stamp=time.strftime('%Y%m%d_%H%M%S')
    material_hg='VWorld_API높이_'+stamp;material_relative='VWorld_시설물상대높이_'+stamp
    if (out/'mutation-001-request.json').exists():raise RuntimeError('Mutation record exists. Inspect previous outcome; do not replay this run.')
    if args.apply:
        report=load(out/'decisions.json')
    else:
        report=match_all(load(out/'footprints.json'),load(out/'features.json'),load(out/'alignment.json'))
        if (out/'relative-samples.json').exists():
            capture=load(out/'relative-samples.json')
            if capture['model']!=load(out/'source.json')['ids']:raise ValueError('Relative samples belong to a different model session')
            report=supplement_relative(report,capture)
        write(out/'decisions.json',report)
    ds=report['decisions'];counts=collections.Counter(d['height_method'] if d['status']=='create' else d['reason'] for d in ds)
    print('Decisions:',dict(counts),flush=True)
    session=Session(Path(args.probe)/'SketchUpMcp.exe',out);command_no=0;made=[];texts=[]
    def mutation(method,**kw):
        nonlocal command_no
        session.root();current=session.tool('get_instance',session_id=session.ids['session_id'])['state']
        if current['model_id']!=session.ids['model_id'] or current['authority']!='mcp':raise RuntimeError('Model/permission changed')
        command_no+=1;payload=dict(session.ids,command_id=current['next_command_id'],expected_context=[],**kw)
        base=out/('mutation-%03d'%command_no);write(str(base)+'-request.json',dict(method=method,arguments=payload))
        result=session.tool(method,**payload);write(str(base)+'-result.json',result)
        if result.get('ok') is False:raise RuntimeError('Mutation failed; inspect record, never retry: '+str(result))
        return dict(result,data=result['result']['data']) if 'result' in result else result
    try:
        if load(out/'source.json')['ids']!=session.ids:raise RuntimeError('Model session changed since scan. Recollect before applying')
        name='geo.vworld-massing-full'
        entries=session.tool('library_list',library_id='user',kind='techniques',state='all',query=name,limit=25)['data']['items']
        if not any(x['technique_ref']['technique_id']==name for x in entries):
            folder=Path(__file__).resolve().parent.parent/'techniques/vworld-massing-full'
            files={p:(folder/p).read_text(encoding='utf-8-sig') for p in ['manifest.json','inputs.schema.json','technique.js','tests.json']}
            saved=session.tool('library_save',library_id='user',technique_id=name,request_id=str(uuid.uuid4()),base_revision=None,files=files,change_summary='One original parent snapshot per full-block batch')
            session.wait(session.tool('library_run',**saved['data']['technique_ref'],request_id=str(uuid.uuid4()),mode='verify',activate_if_passed=True,expected_active_revision=None))
        ref=session.tool('library_get',library_id='user',technique_id=name,sections=['contract'])['data']['technique_ref']
        session.wait(session.tool('library_run',**ref,request_id=str(uuid.uuid4()),mode='verify'))
        jobs=batches(ds);plans=[];waiting_relative=args.apply and args.wait_relative
        expected_relative=sum(d['status']=='skipped' and d['reason'] not in ('invalid_outline','outline_has_holes','outline_not_horizontal','outline_vertex_limit') for d in ds)
        # Plan-only uses existing white material, so it makes no model changes.
        if args.apply:
            for kind,name,rgb in [('hg',material_hg,[225,225,225]),('estimated',material_relative,[234,214,168])]:
                if any(k==kind for k,_ in jobs):mutation('manage_resource',action='create',kind='materials',options=dict(name=name,color_rgb=rgb))
        for i,(kind,items) in enumerate(jobs):
            parents=[]
            for d in items:
                if d['path'][:-1] not in parents:parents.append(d['path'][:-1])
            material=('<auto>' if not args.apply else material_hg if kind=='hg' else material_relative)
            name=('API높이' if kind=='hg' else '시설물상대높이_보완')+'_'+str(i+1)
            buildings=[dict(path=d['path'],expected_ring_mm=d['ring_mm'],height_mm=d['height_mm'],pnu=d['pnu']) for d in items]
            binding=dict(session.ids,expected_context=[],origin_mm=[0,0,0],materials=dict(mass=material),targets={'source'+str(j):p for j,p in enumerate(parents)})
            plan=session.wait(session.tool('library_run',**ref,request_id=str(uuid.uuid4()),mode='plan',params=dict(name=name,buildings=buildings),bindings=binding))
            write(out/('plan-%03d.json'%i),plan);plans.append(dict(index=i,kind=kind,count=len(items),plan_id=plan['plan_id'],plan_hash=plan['plan_hash']))
            if args.apply:
                start=mutation('library_run',request_id=str(uuid.uuid4()),mode='apply',plan_id=plan['plan_id'],plan_hash=plan['plan_hash'])
                result=session.wait(start);write(out/('apply-%03d.json'%i),result)
                pid=result['created'][0]['persistent_id'];children=session.children([pid])
                if len(children)!=len(items):raise RuntimeError('Mass count mismatch; stop without replay')
                made.append(dict(id=pid,kind=kind,count=len(items),children=children));write(out/'created-masses.json',made)
            print('Applied' if args.apply else 'Planned',i+1,'/',len(jobs),name,len(items),flush=True)
            if waiting_relative and i==len(jobs)-1:
                waiting_relative=False;deadline=time.monotonic()+1800;captured=None
                while time.monotonic()<deadline:
                    path=out/'relative-samples.json'
                    if path.exists():
                        try:captured=load(path)
                        except json.JSONDecodeError:captured=None
                    count=len(captured['rows']) if captured else 0
                    if count>=expected_relative:break
                    print('Waiting for relative samples',count,'/',expected_relative,flush=True);time.sleep(15)
                if not captured or len(captured['rows'])<expected_relative:raise RuntimeError('Relative collection incomplete; hg masses preserved, inspect records before continuing')
                if captured['model']!=session.ids:raise RuntimeError('Relative sample model mismatch')
                report=supplement_relative(report,captured);ds=report['decisions'];write(out/'decisions.json',report)
                counts=collections.Counter(d['height_method'] if d['status']=='create' else d['reason'] for d in ds)
                extra=[b for b in batches(ds) if b[0]!='hg']
                if extra:
                    mutation('manage_resource',action='create',kind='materials',options=dict(name=material_relative,color_rgb=[234,214,168]))
                    jobs.extend(extra)
                print('Final decisions:',dict(counts),flush=True)
        write(out/'plans.json',plans)
        if not args.apply:
            print('Plan-only complete. No model changes.',flush=True);return
        # Native annotations are root text entities with leader anchors at each footprint.
        skipped=[d for d in ds if d['status']=='skipped']
        for offset in range(0,len(skipped),32):
            subset=skipped[offset:offset+32]
            steps=[dict(method='annotation',arguments=dict(kind='text',name='VWorld_미생성',options=dict(text=label(d),point_mm=d['point_mm'],offset_mm=[1500,1500,2500]))) for d in subset]
            r=mutation('run_batch',steps=steps)
            ids=[x for step in r['data']['results'] for x in step['created_ids']]
            if len(ids)!=len(subset):raise RuntimeError('Annotation count mismatch')
            texts.extend(dict(id=pid,path=d['path'],text=label(d),point_mm=d['point_mm']) for pid,d in zip(ids,subset));write(out/'created-texts.json',texts)
            print('Labels',len(texts),'/',len(skipped),flush=True)
        def group(ids,name):
            if not ids:return None
            # A root hierarchy respects the native 25-container grouping bound.
            while len(ids)>25:
                parents=[]
                for start in range(0,len(ids),25):
                    chunk=ids[start:start+25]
                    if len(chunk)==1:parents+=chunk;continue
                    r=mutation('group_entities',entity_ids=chunk);parents.append(r['data']['created'][0]['persistent_id'])
                ids=parents
            if len(ids)>1:
                r=mutation('group_entities',entity_ids=ids);pid=r['data']['created'][0]['persistent_id']
            else:pid=ids[0]
            mutation('update_entity_properties',entity_ids=[pid],properties=dict(name=name));return pid
        categories=[]
        for kind in ('hg','estimated'):
            ids=[m['id'] for m in made if m['kind']==kind]
            pid=group(ids,'VWorld_API높이' if kind=='hg' else 'VWorld_시설물상대높이_보완')
            if pid:categories.append(pid)
        root=group(categories,'VWorld_3Dblock전체_'+str(sum(m['count'] for m in made))+'동_'+stamp)
        # Preserve prior work while removing overlapping display of the old trial masses.
        old=[x['persistent_id'] for x in session.children([]) if x['name']=='VWorld_SITE50m_건물매스_18동']
        if old:mutation('update_entity_properties',entity_ids=old,properties=dict(hidden=True))
        write(out/'completed.json',dict(root_id=root,masses=sum(m['count'] for m in made),texts=len(texts),counts=dict(counts),hidden_previous_groups=old,ids=session.ids,model_after=session.root()))
        print('Complete:',root,'masses',sum(m['count'] for m in made),'texts',len(texts),flush=True)
    finally:session.c.close()

if __name__=='__main__':
    ap=argparse.ArgumentParser();ap.add_argument('--probe',required=True);ap.add_argument('--output',required=True);ap.add_argument('--apply',action='store_true');ap.add_argument('--wait-relative',action='store_true');run(ap.parse_args())
