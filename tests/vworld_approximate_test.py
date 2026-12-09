import sys,unittest
from pathlib import Path
sys.path.insert(0,str(Path(__file__).resolve().parent.parent/'scripts'))
from vworld_approximate import height,match_all,supplement_relative
class ApproximateTests(unittest.TestCase):
    def test_direct_height_preferred(self):self.assertEqual(height({'hg':8,'ground_floor_co':3})[:2],(8,'hg'))
    def test_zero_falls_back_to_floors(self):self.assertEqual(height({'hg':0,'ground_floor_co':2},3.3)[:2],(6.6,'floors_x_3.3'))
    def test_no_invented_height(self):self.assertEqual(height({'hg':0,'ground_floor_co':0})[0],None)
    def test_invalid_floor_count(self):
        for n in [-1,.5,100,float('nan')]:self.assertIsNone(height({'hg':None,'ground_floor_co':n})[0])
    def fixture(self):
        a=dict(lon0=0,lat0=0,origin_mm=[0,0],mm_per_lon_degree=1000,mm_per_lat_degree=1000)
        f=dict(path=['1','2'],loops=[[[0,0,0],[10000,0,0],[10000,10000,0],[0,10000,0]]])
        g=dict(id='a',geometry=dict(type='Polygon',coordinates=[[[0,0],[10,0],[10,10],[0,10],[0,0]]]),properties=dict(pnu='123',hg=0,ground_floor_co=3))
        return a,f,g
    def test_original_preserved_with_estimate(self):
        a,f,g=self.fixture();d=match_all([f],[g],a,3.3)['decisions'][0]
        self.assertEqual(d['status'],'create');self.assertEqual(d['height_m'],9.9);self.assertEqual(d['ring_mm'],f['loops'][0])
    def test_ambiguity_keeps_candidate_height(self):
        a,f,g=self.fixture();g2=dict(g,id='b',properties=dict(g['properties'],pnu='456'));d=match_all([f],[g,g2],a,3.3)['decisions'][0]
        self.assertEqual(d['reason'],'ambiguous_candidates');self.assertEqual(d['height_m'],9.9);self.assertEqual(len(d['candidates']),2)
    def test_hole_skipped_but_height_retained(self):
        a,f,g=self.fixture();f['loops'].append([[1000,1000,0],[2000,1000,0],[2000,2000,0]])
        d=match_all([f],[g],a,3.3)['decisions'][0];self.assertEqual(d['reason'],'outline_has_holes');self.assertEqual(d['height_m'],9.9)
    def test_no_matching_building(self):
        a,f,g=self.fixture();d=match_all([f],[],a)['decisions'][0]
        self.assertEqual(d['reason'],'no_corresponding_building');self.assertIsNone(d['height_m'])
    def test_request_specific_fids_deduplicated(self):
        a,f,g=self.fixture();r=match_all([f],[g,dict(g,id='other-response-fid')],a,3.3)
        self.assertEqual(r['duplicate_api_rows'],1);self.assertEqual(r['decisions'][0]['status'],'create')
    def test_default_does_not_use_floors(self):self.assertIsNone(height({'hg':0,'ground_floor_co':3})[0])
    def relative_case(self,values,hg=0):
        a,f,g=self.fixture();g['properties']['hg']=hg;r=match_all([f],[g],a)
        capture=dict(rows=[dict(path=f['path'],samples=[dict(surface_m=40+x,terrain_m=40,relative_m=x) for x in values])])
        return supplement_relative(r,capture)['decisions'][0]
    def test_hg_always_preferred(self):
        d=self.relative_case([8,9,10],hg=12);self.assertEqual(d['height_m'],12);self.assertEqual(d['height_method'],'hg')
    def test_relative_uses_median(self):
        d=self.relative_case([8,9,10]);self.assertEqual(d['height_m'],9);self.assertEqual(d['height_method'],'facility_relative')
    def test_ground_only_is_not_a_building(self):self.assertEqual(self.relative_case([0,0,.1])['status'],'skipped')
    def test_unstable_relative_is_reported_not_applied(self):
        d=self.relative_case([3,10,25]);self.assertEqual(d['status'],'skipped');self.assertEqual(d['relative_height_m'],10)
    def test_single_surface_sample_insufficient(self):
        d=self.relative_case([9]);self.assertEqual(d['status'],'skipped')
        self.assertEqual(d['relative_height_m'],9);self.assertEqual(d['relative_valid_samples'],1)
if __name__=='__main__':unittest.main()
