# encoding: UTF-8
require 'minitest/autorun'
require_relative 'support/component_double'
require_relative '../extension/su_pipe_probe/command_executor'
class ComponentEditTest < Minitest::Test
  def setup
    @model=SketchupDouble::Model.new
    @a=@model.add(100,'ComponentInstance')
    @a.definition.entities.add_face([[0,0,0],[2,0,0],[2,3,0],[0,3,0]])
    @a.definition.entities.add_line([0,0,0],[0,0,4])
    @a.definition.invalidate_bounds
    @b=@model.copy_entity(@a,@model.entities)
    @c=@model.copy_entity(@a,@model.entities)
    @executor=SUPipeProbe::CommandExecutor.new(@model)
  end
  def call(action,fields={})
    @executor.call('component_edit',{'expected_context'=>[],'action'=>action,'entity_ids'=>['100'],'options'=>{}}.merge(fields))
  end
  def reject(code)
    e=assert_raises(SUPipeProbe::CommandError) { yield };assert_equal code,e.code
  end
  def world_points(entity)
    entity.definition.entities.select { |e| e.typename=='Edge' }.flat_map { |e| [e.start.position,e.end.position].map { |p| p.transform(entity.transformation).to_a } }
  end
  def test_partition_selected_copies_share_new_definition_undo_restores
    original=@a.definition
    call('partition','entity_ids'=>[@a,@b].map { |e| e.persistent_id.to_s })
    assert_same @a.definition,@b.definition
    refute_same original,@a.definition
    assert_same original,@c.definition
    assert_equal 1,@model.commits
    @model.undo
    assert_same original,@a.definition
    assert_same original,@b.definition
  end
  def test_precise_dimensions_preserve_center_with_rotated_mirrored_scale
    @a.transformation=Geom::Transformation.new(Matrix[[0,-3,0,10],[2,0,0,20],[0,0,-4,30],[0,0,0,1]])
    center=Geom::Point3d.new(1,1.5,2)
    before=center.transform(@a.transformation)
    call('resize','options'=>{'size_mm'=>[500,600,700],'anchor'=>[0.5,0.5,0.5]})
    assert_in_delta 0,center.transform(@a.transformation).distance(before),1e-7
    axes=@executor.send(:component_axes,@a.transformation)
    axes.zip([2,3,4],[500,600,700]).each { |s,d,w| assert_in_delta w,s*d*25.4,0.0001 }
    assert_same @a.definition,@b.definition
  end
  def test_reset_scale_keeps_anchor_and_reflection
    @a.transformation=Geom::Transformation.new(Matrix[[-2,0,0,10],[0,3,0,20],[0,0,4,30],[0,0,0,1]])
    call('reset_scale')
    assert_equal [-1,1,1],[@a.transformation.to_a[0],@a.transformation.to_a[5],@a.transformation.to_a[10]]
    assert_equal [10,20,30],@a.transformation.origin.to_a
  end
  def test_axis_rebase_preserves_all_geometry_and_undo
    before=[world_points(@a),world_points(@b)]
    call('set_axes','scope'=>'definition','options'=>{'origin_mm'=>[25.4,50.8,0],'xaxis'=>[0,1,0],'yaxis'=>[-1,0,0]})
    assert_equal before,[world_points(@a),world_points(@b)]
    assert_equal [1,2,0],@a.transformation.origin.to_a
    @model.undo
    assert_equal before,[world_points(@a),world_points(@b)]
    assert_equal [0,0,0],@a.transformation.origin.to_a
  end
  def test_bake_scale_isolates_one_copy_and_preserves_world_geometry
    @a.transformation=Geom::Transformation.scaling(Geom::Point3d.new(0,0,0),2,3,4)
    before=world_points(@a);original=@b.definition
    call('bake_scale')
    refute_same original,@a.definition
    assert_same original,@b.definition
    assert_equal before,world_points(@a)
    assert_equal [1,1,1],@executor.send(:component_axes,@a.transformation)
  end
  def test_preview_validates_without_partition_or_operations
    original=@a.definition
    call('partition','dry_run'=>true)
    call('bake_scale','dry_run'=>true)
    assert_same original,@a.definition
    assert_equal 0,@model.starts
  end
  def test_shared_nested_edit_explicit_scope_and_locked_occurrences
    child=@model.add_child(@a,200)
    args={'expected_context'=>[],'target_path'=>['100'],'entity_ids'=>['200'],'properties'=>{'name'=>'shared'}}
    reject('shared_edit_context') { @executor.call('update_entity_properties',args) }
    @executor.call('update_entity_properties',args.merge('edit_scope'=>'definition'))
    assert_equal 'shared',@b.definition.entities.find { |e| e.persistent_id==200 }.name
    @b.locked=true
    reject('locked_context') { @executor.call('update_entity_properties',args.merge('edit_scope'=>'definition')) }
  end
  def test_invalid_axes_and_shear_fail_before_mutation
    reject('invalid_arguments') { call('set_axes','options'=>{'origin_mm'=>[0,0,0],'xaxis'=>[1,0,0],'yaxis'=>[1,1,0]}) }
    @a.transformation=Geom::Transformation.new(Matrix[[1,1,0,0],[0,1,0,0],[0,0,1,0],[0,0,0,1]])
    reject('unsupported_transform') { call('reset_scale') }
    assert_equal 0,@model.starts
  end
  def test_locked_unselected_copy_does_not_block_instance_isolation_or_transform
    @b.locked=true
    call('resize','options'=>{'size_mm'=>[100,200,300]})
    original=@b.definition
    call('bake_scale')
    refute_same original,@a.definition
    assert_same original,@b.definition
    reject('locked_context') { call('set_axes','entity_ids'=>[@c.persistent_id.to_s],'scope'=>'definition','options'=>{'origin_mm'=>[0,0,0],'xaxis'=>[1,0,0],'yaxis'=>[0,1,0]}) }
  end
  def test_nested_replacement_preserves_parent_transform_and_shared_occurrences
    child=@model.add_child(@a,200,'ComponentInstance')
    replacement=@model.add(300,'ComponentInstance')
    child.transformation=Geom::Transformation.translation([3,4,5])
    before=[@a.transformation.to_a,child.transformation.to_a]
    @executor.call('component','expected_context'=>[],'target_path'=>['100'],'edit_scope'=>'definition','action'=>'replace','options'=>{'entity_ids'=>['200'],'definition_id'=>'definition:'+replacement.definition.entityID.to_s})
    assert_same replacement.definition,child.definition
    assert_equal before,[@a.transformation.to_a,child.transformation.to_a]
    assert_same child,@b.definition.entities.find { |e| e.persistent_id==200 }
    assert_nil @model.active_path
  end
  def test_raw_edit_inside_rotated_scaled_parent_uses_model_coordinates
    @a.make_unique
    @a.transformation=Geom::Transformation.new(Matrix[[0,-3,0,10],[2,0,0,20],[0,0,4,30],[0,0,0,1]])
    @executor.call('edit_geometry','expected_context'=>[],'target_path'=>['100'],'action'=>'add_points','options'=>{'points_mm'=>[[254,508,762]]})
    point=@a.definition.entities.find { |e| e.typename=='ConstructionPoint' }
    assert_in_delta 0,point.position.transform(@a.transformation).distance(Geom::Point3d.new(10,20,30)),1e-7
    refute @b.definition.entities.any? { |e| e.typename=='ConstructionPoint' }
    assert_nil @model.active_path
  end
  def test_mutation_failure_restores_all_definitions_and_geometry
    before=world_points(@a);original=@a.definition
    @b.fail_write=:transformation
    assert_raises(RuntimeError) { call('set_axes','scope'=>'definition','options'=>{'origin_mm'=>[25.4,0,0],'xaxis'=>[1,0,0],'yaxis'=>[0,1,0]}) }
    assert_equal before,world_points(@a)
    assert_same original,@a.definition
    assert_equal 1,@model.aborts
  end
end
