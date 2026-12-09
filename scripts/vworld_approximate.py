"""Auditable approximate footprint matching; never equates zero with zero height."""
import math
from vworld_massing_geometry import bounds,box_overlap,triangles,triangle_intersection_area,signed_area,to_model

def height(p,floor_height=None):
    def number(v):
        try:
            x=float(v)
            return x if math.isfinite(x) else None
        except (TypeError,ValueError):return None
    h=number(p.get('hg'));floors=number(p.get('ground_floor_co'))
    if h is not None and .5<=h<=300:return h,'hg',floors
    if floor_height is not None and floors is not None and floors.is_integer() and 1<=floors<=60:return round(floors*floor_height,3),'floors_x_'+str(floor_height),floors
    return None,'unavailable',floors

def match_all(footprints,features,alignment,floor_height=None):
    import json
    candidates=[];invalid=[];seen=set();duplicates=0
    for feature in features:
        key=json.dumps([feature.get('geometry'),feature.get('properties')],sort_keys=True)
        if key in seen:duplicates+=1;continue
        seen.add(key)
        try:
            g=feature['geometry'];polys=g['coordinates'] if g['type']=='MultiPolygon' else [g['coordinates']]
            rings=[(1 if i==0 else -1,[to_model(p,alignment) for p in r]) for poly in polys for i,r in enumerate(poly)]
            a=sum(sign*abs(signed_area(r)) for sign,r in rings);b=bounds([p for _,r in rings for p in r])
            if a<=1:raise ValueError('zero area')
            candidates.append(dict(feature=feature,area=a,box=b,center=[(b[0]+b[2])/2,(b[1]+b[3])/2],triangles=[(sign,t) for sign,r in rings for t in triangles(r)]))
        except (ValueError,TypeError,KeyError):invalid.append(feature.get('id'))
    decisions=[]
    for f in footprints:
        ring=f['loops'][0];box=bounds(ring);center=[(box[0]+box[2])/2,(box[1]+box[3])/2,ring[0][2]];a=abs(signed_area(ring));scores=[]
        base=dict(path=f['path'],ring_mm=ring,point_mm=center,hole_count=len(f['loops'])-1)
        try:ts=triangles(ring)
        except ValueError:
            decisions.append(dict(base,status='skipped',reason='invalid_outline',height_m=None,height_method='unavailable'));continue
        for c in candidates:
            distance=math.dist(center[:2],c['center']);ratio=a/c['area']
            overlap=0
            if box_overlap(box,c['box']):overlap=max(0,sum(sign*triangle_intersection_area(t,u) for t in ts for sign,u in c['triangles']))
            coverage=min(1,overlap/a) if a else 0;iou=overlap/max(1,a+c['area']-overlap)
            # Nearby fallback is bounded by both area and center distance.
            near=distance<=5000 and .5<=ratio<=2
            if overlap<1 and not near:continue
            scores.append(dict(candidate=c,coverage=coverage,iou=iou,center_distance_mm=distance,area_ratio=ratio,near=near,score=iou+.03*coverage))
        scores.sort(key=lambda x:x['score'],reverse=True);best=scores[0] if scores else None
        reason=None;quality=None
        if not best:reason='no_corresponding_building'
        else:
            if best['coverage']>=.45 and best['iou']>=.25:quality='overlap'
            elif best['coverage']>=.2 and best['iou']>=.1:quality='relaxed_overlap'
            elif best['near']:quality='nearby_5m'
            else:reason='outline_mismatch'
            # Do not transfer a height if two candidates are essentially tied.
            if len(scores)>1 and scores[1]['score']>=max(.01,best['score'])*.9:reason='ambiguous_candidates'
        props=best['candidate']['feature']['properties'] if best else {}
        h,method,floors=height(props,floor_height)
        if reason is None and h is None:reason='height_and_floors_unavailable'
        if reason is None and base['hole_count']:reason='outline_has_holes'
        if reason is None and not 3<=len(ring)<=64:reason='outline_vertex_limit'
        if reason is None and max(p[2] for p in ring)-min(p[2] for p in ring)>.1:reason='outline_not_horizontal'
        details=[]
        for s in scores[:3]:
            p=s['candidate']['feature']['properties'];ch,cm,cf=height(p,floor_height)
            details.append(dict(feature_id=s['candidate']['feature'].get('id'),pnu=p.get('pnu'),height_m=ch,height_method=cm,raw_hg=p.get('hg'),floors=cf,coverage=s['coverage'],iou=s['iou'],center_distance_mm=s['center_distance_mm']))
        decisions.append(dict(base,status='skipped' if reason else 'create',reason=reason,pnu=str(props.get('pnu') or ''),feature_id=best['candidate']['feature'].get('id') if best else None,height_m=h,height_mm=h*1000 if h else None,height_method=method,raw_hg=props.get('hg'),ground_floors=floors,match_quality=quality,candidates=details,updated_at=props.get('last_updt_dt')))
    # Multiple source pieces may represent one API footprint. Permit those pieces,
    # retain source ids and candidate id; do not merge or invent a new outline.
    return dict(decisions=decisions,invalid_api_geometry=invalid,duplicate_api_rows=duplicates,floor_height_m=floor_height)

def supplement_relative(report,capture):
    """Use independently sampled original-footprint surfaces only when hg failed.

    No floors or neighbors. Require >=3 usable surface/terrain pairs and a
    reasonably stable sample range; keep every rejected measurement as evidence.
    """
    import statistics
    by_path={'/'.join(r['path']):r for r in capture.get('rows',[])}
    for d in report['decisions']:
        if d['status']=='create' or d['reason'] in ('invalid_outline','outline_has_holes','outline_not_horizontal','outline_vertex_limit'):continue
        r=by_path.get('/'.join(d['path']))
        if r is None:continue
        d['relative_capture']=r
        values=[]
        for s in r.get('samples',[]):
            top=s.get('surface_m');ground=s.get('terrain_m');value=s.get('relative_m')
            if not all(isinstance(x,(float,int)) and math.isfinite(x) for x in (top,ground,value)):continue
            if abs(top-ground-value)>.01:continue
            if 1.5<=value<=150:values.append(value)
        d['relative_valid_samples']=len(values)
        if values:
            d['relative_height_m']=round(statistics.median(values),2)
            d['relative_spread_m']=round(max(values)-min(values),2)
        if len(values)<3:
            d['relative_status']='insufficient_surface_samples';continue
        median=statistics.median(values);spread=max(values)-min(values)
        d['relative_height_m']=round(median,2);d['relative_spread_m']=round(spread,2)
        if spread>max(5,median*.5):
            d['relative_status']='unstable_surface_samples';continue
        # Measurements are inside the original polygon: no WFS correspondence is
        # needed for this independent source. Preserve the prior matching reason.
        d['prior_reason']=d['reason'];d['status']='create';d['reason']=None
        d['height_m']=round(median,2);d['height_mm']=round(median,2)*1000
        d['height_method']='facility_relative';d['relative_status']='accepted'
        if len(d['pnu'])!=19:d['pnu']='0000000000000000000'
    return report
