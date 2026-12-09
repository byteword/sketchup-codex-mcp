# encoding: UTF-8
require 'minitest/autorun'
require_relative 'support/component_double'
require_relative '../extension/su_pipe_probe/command_executor'
class ShapeToolsTest < Minitest::Test
  def setup;@model=SketchupDouble::Model.new;@executor=SUPipeProbe::CommandExecutor.new(@model);end
  def plan(method,*args);@executor.send(method,*args);end
  def reject(code);e=assert_raises(SUPipeProbe::CommandError) { yield };assert_equal code,e.code;end
  def outline;[[0,0,0],[1000,0,0],[1000,800,0],[0,800,0]];end
  def call(method,o,extra={});@executor.call(method,{'name'=>'Shape','expected_context'=>[],'options'=>o}.merge(extra));end
  def test_profile_projection_retains_ridge_and_exact_height
    p=plan(:shape_project,outline,'profile',{},[[0,0,0],[500,0,300],[1000,0,0]])
    assert_equal 300,p['points'].map(&:last).max
    assert p['points'].select { |q| q[0]==500 }.all? { |q| q[2]==300 }
    p['triangles'].each do |t|
      xs=t.map { |i| p['points'][i][0] };refute xs.min<500 && xs.max>500
    end
  end
  def test_concave_plan_is_clipped_without_filling_its_notch
    points=[[0,0,0],[1000,0,0],[1000,300,0],[300,300,0],[300,800,0],[0,800,0]]
    p=plan(:shape_project,points,'profile',{},[[0,0,100],[1000,0,200]])
    area=p['triangles'].inject(0.0) { |s,t| s+plan(:shape_area,t.map { |i| p['points'][i] }).abs }
    assert_in_delta 450000,area,0.001
  end
  def test_profile_rejects_short_coverage_and_backtracking
    reject('projection_incomplete') { plan(:shape_project,outline,'profile',{},[[10,0,0],[1000,0,300]]) }
    reject('invalid_geometry') { plan(:shape_project,outline,'profile',{},[[0,0,0],[700,0,100],[600,0,200],[1000,0,200]]) }
  end
  def test_surface_projection_clips_two_target_planes_and_preserves_seam
    roof=[[[0,0,100],[1000,0,300],[1000,800,300]],[[0,0,100],[1000,800,300],[0,800,100]]]
    p=plan(:shape_project,outline,'surface',{},roof)
    assert p['points'].all? { |q| (q[2]-100-0.2*q[0]).abs<1e-6 }
    assert_in_delta 800000,p['triangles'].inject(0.0) { |sum,t| sum+plan(:shape_area,t.map { |i| p['points'][i] }).abs },0.001
  end
  def test_surface_rejects_vertical_faces_holes_layers_and_wrong_direction
    t=[[0,0,100],[1000,0,100],[1000,800,100]]
    reject('projection_incomplete') { plan(:shape_project,outline,'surface',{},[t]) }
    reject('ambiguous_projection') { plan(:shape_project,outline,'surface',{},[t,[[0,0,100],[1000,800,100],[0,800,100]],t]) }
    reject('unsupported_surface') { plan(:shape_project,outline,'surface',{},[[[0,0,0],[0,0,100],[0,100,0]]]) }
    reject('projection_direction') { plan(:shape_project,outline,'profile',{'direction'=>'down'},[[0,0,100],[1000,0,100]]) }
  end
  def test_planar_spiral_and_clockwise_helix_endpoints
    flat=plan(:shape_spiral,{'radius_start_mm'=>100,'radius_end_mm'=>300,'turns'=>2})
    assert flat['points'].all? { |p| p[2]==0 }
    assert_in_delta 300,flat['points'].last[0],1e-6
    helix=plan(:shape_spiral,{'radius_start_mm'=>100,'pitch_mm'=>200,'turns'=>2,'handedness'=>'cw'})
    assert_equal 400,helix['points'].last[2]
    assert_operator helix['points'][1][1],:<,0
  end
  def test_constant_slope_uses_spiral_arc_length_not_constant_pitch
    p=plan(:shape_spiral,{'radius_start_mm'=>100,'radius_end_mm'=>200,'slope_degrees'=>30,'segments_per_turn'=>256})['points']
    ratios=p.each_cons(2).map { |a,b| (b[2]-a[2])/Math.sqrt((b[0]-a[0])**2+(b[1]-a[1])**2) }
    ratios.each { |s| assert_in_delta Math.tan(Math::PI/6),s,0.0001 }
  end
  def test_spiral_ribbon_thick_ramp_and_thread_topology
    ribbon=plan(:shape_spiral,{'kind'=>'ribbon','width_mm'=>200,'pitch_mm'=>1000})
    refute ribbon['closed'];assert_equal 96,ribbon['triangles'].length
    ramp=plan(:shape_spiral,{'kind'=>'ribbon','width_mm'=>200,'pitch_mm'=>1000,'thickness_mm'=>20})
    assert ramp['closed']
    thread=plan(:shape_spiral,{'kind'=>'thread','radius_start_mm'=>100,'pitch_mm'=>50,'turns'=>2,'thread_depth_mm'=>10})
    assert thread['closed'];assert_equal 578,thread['triangles'].length
  end
  def test_spiral_custom_chute_profile_and_overlap_guards
    p=plan(:shape_spiral,{'kind'=>'ribbon','pitch_mm'=>1000,'section_mm'=>[[-150,100],[-100,0],[100,0],[150,100]]})
    assert_equal 288,p['triangles'].length
    reject('invalid_geometry') { plan(:shape_spiral,{'kind'=>'ribbon','turns'=>2,'pitch_mm'=>0}) }
    reject('invalid_geometry') { plan(:shape_spiral,{'kind'=>'ribbon','radius_start_mm'=>50,'width_mm'=>200}) }
    reject('invalid_arguments') { plan(:shape_spiral,{'pitch_mm'=>100,'slope_degrees'=>30}) }
  end
  def test_stair_treads_are_horizontal_closed_and_have_correct_rise
    p=plan(:shape_spiral,{'kind'=>'stairs','pitch_mm'=>3200,'steps'=>16,'width_mm'=>600,'thickness_mm'=>40})
    assert_equal 16,p['parts'].length
    p['parts'].each_with_index do |part,i|
      assert part['closed'];actual=part['points'].map(&:last).uniq.sort;assert_equal 2,actual.length;[(i+1)*200-40,(i+1)*200].zip(actual).each { |a,b| assert_in_delta a,b,1e-6 }
    end
  end
  def test_closed_flat_ring_has_no_duplicate_caps_and_thread_one_turn_cannot_overlap
    ring=plan(:shape_spiral,{'kind'=>'ribbon','thickness_mm'=>20,'width_mm'=>200,'pitch_mm'=>0})
    assert ring['closed']
    reject('invalid_geometry') { plan(:shape_spiral,{'kind'=>'thread','pitch_mm'=>30,'thread_height_mm'=>40,'turns'=>1}) }
    reject('invalid_geometry') { plan(:shape_spiral,{'kind'=>'curve','turns'=>2,'pitch_mm'=>0}) }
  end
  def test_stairs_reject_tread_collision
    reject('invalid_geometry') { plan(:shape_spiral,{'kind'=>'stairs','pitch_mm'=>100,'steps'=>16,'thickness_mm'=>40}) }
  end
  def test_bezier_curve_known_midpoint_and_endpoints
    p=plan(:shape_bezier,'curve',[[0,0,0],[100,200,100],[200,0,0]],{'segments'=>4})['points']
    assert_equal [0,0,0],p.first;assert_equal [200,0,0],p.last;assert_equal [100,100,50],p[2]
  end
  def test_tensor_bezier_patch_matches_bilinear_corners_and_center
    p=plan(:shape_bezier,'surface',[[[0,0,0],[1000,0,100]],[[0,1000,100],[1000,1000,0]]],{'segments_u'=>2,'segments_v'=>2})
    assert_equal 8,p['triangles'].length
    assert_includes p['points'],[500,500,50]
    assert_includes p['points'],[1000,1000,0]
  end
  def test_degenerate_and_ragged_bezier_inputs_rejected
    reject('invalid_geometry') { plan(:shape_bezier,'curve',[[0,0,0],[0,0,0]],{}) }
    reject('invalid_arguments') { plan(:shape_bezier,'surface',[[[0,0,0],[1,0,0]],[[0,1,0]]],{}) }
  end
  def test_source_edges_as_bezier_controls_preserved_with_one_undo
    a=@model.entities.add_line([0,0,0],[4,8,0]);b=@model.entities.add_line([4,8,0],[8,0,0])
    paths=[a,b].map { |e| [e.persistent_id.to_s] }
    before=@model.entities.to_a.dup
    result=call('create_bezier',{'control_paths'=>paths,'segments'=>12})
    assert_equal 13,result['planned']['point_count'];assert a.valid?;assert b.valid?
    assert_equal 1,@model.commits
    @model.undo;assert_equal before,@model.entities.to_a
  end
  def test_nested_source_and_output_use_full_world_transform
    parent=@model.add(100);parent.transformation=Geom::Transformation.scaling(Geom::Point3d.new(0,0,0),2,3,4)
    a=parent.entities.add_line([0,0,0],[1,2,0]);b=parent.entities.add_line([1,2,0],[2,0,0])
    result=call('create_bezier',{'control_paths'=>[a,b].map { |e| ['100',e.persistent_id.to_s] },'segments'=>8},{'target_path'=>['100']})
    assert_equal ['100'],result['target_path']
    assert_in_delta 101.6,result['planned']['bounds_mm']['max'][0],1e-6
    assert_nil @model.active_path
  end
  def test_profile_face_upper_silhouette_and_preview_do_not_change_sources
    face=@model.entities.add_face([[0,0,0],[40,0,0],[40,0,10],[20,0,20],[0,0,10]])
    result=call('project_surface',{'outline_mm'=>outline,'profile_path'=>[face.persistent_id.to_s]},'dry_run'=>true)
    assert_equal 508,result['planned']['bounds_mm']['max'][2]
    assert_equal 0,@model.starts;assert face.valid?
  end
  def test_native_creation_failure_aborts_and_restores_geometry
    @model.fail_face_after=1
    assert_raises(RuntimeError) { call('project_surface',{'outline_mm'=>outline,'profile_mm'=>[[0,0,100],[1000,0,200]]}) }
    assert_equal 1,@model.aborts;assert_empty @model.entities.to_a
  end
  def test_native_mesh_and_stair_builds_validate_closed_parts
    p=call('create_spiral',{'kind'=>'stairs','steps'=>4,'pitch_mm'=>1000,'tread_segments'=>2})
    assert_equal 4,p['planned']['part_count'];assert_equal 1,@model.commits
    assert_equal 1,@model.entities.length
  end
end
