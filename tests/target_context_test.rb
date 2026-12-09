# encoding: UTF-8
require 'minitest/autorun'
require_relative 'support/drawing_double'
require_relative '../extension/su_pipe_probe/command_executor'

class TargetContextTest < Minitest::Test
  def setup
    @model = SketchupDouble::Model.new
    @outer = @model.add(100)
    @parent = @model.add_child(@outer, 200, 'ComponentInstance')
    @child = @model.add_child(@parent, 300)
    @sibling = @model.add_child(@parent, 301, 'ComponentInstance')
    @executor = SUPipeProbe::CommandExecutor.new(@model)
    @model.selection.add([@outer])
    @camera = @model.active_view.camera
  end

  def call(method, args = {})
    @executor.call(method, {'expected_context'=>[], 'target_path'=>%w[100 200], 'entity_ids'=>['300']}.merge(args))
  end

  def rejected(code)
    error = assert_raises(SUPipeProbe::CommandError) { yield }
    assert_equal code, error.code
  end

  def assert_preserved
    assert_equal [@outer], @model.entities.to_a
    assert_same @model, @outer.parent
    assert_same @outer.definition, @parent.parent
    assert_same @parent.definition, @child.parent
    assert_nil @model.active_path
    assert_equal [@outer], @model.selection
    assert_same @camera, @model.active_view.camera
  end

  def test_nested_properties_preserve_structure_and_undo_once
    result = call('update_entity_properties', 'entity_ids'=>%w[300 301], 'properties'=>{'name'=>'내부 부재', 'material'=>'콘크리트'})
    assert_equal %w[100 200], result['target_path']
    assert_equal '내부 부재', @child.name
    assert_equal '내부 부재', @sibling.name
    assert_preserved
    assert_equal 1, @model.commits
    @model.undo
    assert_equal 'block', @child.name
    assert_nil @sibling.material
  end

  def test_model_axis_move_through_multiple_rotated_scaled_mirrored_ancestors
    @outer.transformation = Geom::Transformation.new(Matrix[[0,-3,0,100],[2,0,0,200],[0,0,-4,0],[0,0,0,1]])
    @parent.transformation = Geom::Transformation.translation([5,6,7])
    before = (@outer.transformation * @parent.transformation * @child.transformation).origin.to_a.map { |n| n*25.4 }
    result = call('move_entities', 'delta_mm'=>[1000,2000,-3000])
    result['after'][0]['model_origin_mm'].zip(before, [1000,2000,-3000]).each { |a,b,d| assert_in_delta b+d,a,0.0001 }
    assert_preserved
    assert_equal 1, @model.commits
  end

  def test_rotation_and_scaling_use_model_pivot
    @outer.transformation = Geom::Transformation.translation([10,20,0])
    call('rotate_entities', 'pivot_mm'=>[254,508,0], 'axis'=>[0,0,1], 'angle_degrees'=>90)
    call('scale_entities', 'pivot_mm'=>[254,508,0], 'factors'=>[2,3,4])
    world = @outer.transformation * @parent.transformation * @child.transformation
    assert_in_delta(-2, world.to_a[4], 0.0001)
    assert_in_delta 3, world.to_a[1], 0.0001
    assert_in_delta 4, world.to_a[10], 0.0001
    assert_preserved
  end

  def test_preview_has_no_model_or_ui_effect
    call('move_entities', 'delta_mm'=>[100,0,0], 'dry_run'=>true)
    call('update_entity_properties', 'properties'=>{'name'=>'preview'}, 'dry_run'=>true)
    call('create_box', 'name'=>'box', 'origin_mm'=>[100,200,300], 'size_mm'=>[10,20,30], 'dry_run'=>true)
    assert_equal 'block', @child.name
    assert_equal [0,0,0], @child.transformation.origin.to_a
    assert_equal 0, @model.starts
    assert_preserved
  end

  def test_nested_creation_and_both_duplicate_types_return_full_paths
    @outer.transformation = Geom::Transformation.translation([50,60,70])
    created = call('create_box', 'name'=>'nested box', 'origin_mm'=>[100,200,300], 'size_mm'=>[10,20,30])['created'].first
    assert_equal %w[100 200], created['parent_path']
    assert_equal %w[100 200]+[created['persistent_id']], created['instance_path']
    assert_equal [100,200,300], created['model_bounds']['min']
    copies = call('duplicate_entities', 'entity_ids'=>%w[300 301], 'delta_mm'=>[500,0,0])['created']
    assert copies.all? { |e| e['parent_path'] == %w[100 200] }
    group = @model.find_entity_by_persistent_id(copies[0]['persistent_id'].to_i)
    component = @model.find_entity_by_persistent_id(copies[1]['persistent_id'].to_i)
    refute_same @child.definition, group.definition
    assert_same @sibling.definition, component.definition
    assert_preserved
    @model.undo
    refute group.valid?
    refute component.valid?
  end

  def test_nested_erase_and_group_keep_outer_parents
    call('erase_entities', 'entity_ids'=>['301'])
    refute @sibling.valid?
    assert_preserved
    @model.undo
    assert @sibling.valid?
    grouped = call('group_entities', 'entity_ids'=>%w[300 301])
    assert_equal %w[100 200], grouped['created'].first['parent_path']
    group = @model.find_entity_by_persistent_id(grouped['created'].first['persistent_id'].to_i)
    assert_same group.definition, @child.parent
    assert_equal %w[100 200]+[group.persistent_id.to_s,'300'], grouped['child_paths'].first
    @model.undo
    assert_preserved
  end

  def test_partial_failure_aborts_and_clears_context_for_next_call
    @sibling.fail_write = :name
    assert_raises(RuntimeError) { call('update_entity_properties', 'entity_ids'=>%w[300 301], 'properties'=>{'name'=>'failed'}) }
    assert_equal 'block', @child.name
    assert_equal 1, @model.aborts
    @executor.call('update_entity_properties', 'expected_context'=>[], 'entity_ids'=>['100'], 'properties'=>{'name'=>'outer'})
    assert_equal 'outer', @outer.name
    assert_equal 'block', @child.name
    assert_preserved
  end

  def test_stale_wrong_and_raw_parent_paths_are_rejected
    rejected('target_path_mismatch') { call('move_entities', 'target_path'=>%w[200 100], 'delta_mm'=>[1,0,0]) }
    rejected('target_path_mismatch') { call('move_entities', 'target_path'=>['999'], 'delta_mm'=>[1,0,0]) }
    @parent.valid = false
    rejected('target_path_mismatch') { call('move_entities', 'delta_mm'=>[1,0,0]) }
    @parent.valid, @parent.type = true, 'Edge'
    rejected('target_path_mismatch') { call('move_entities', 'delta_mm'=>[1,0,0]) }
    assert_equal 0, @model.starts
  end

  def test_targets_must_belong_to_resolved_parent
    rejected('entity_context_mismatch') { call('move_entities', 'entity_ids'=>['100'], 'delta_mm'=>[1,0,0]) }
    rejected('entity_context_mismatch') { call('move_entities', 'target_path'=>['100'], 'delta_mm'=>[1,0,0]) }
    assert_equal 0, @model.starts
  end

  def test_locked_and_shared_ancestors_block_real_and_preview_edits
    @outer.locked = true
    rejected('locked_context') { call('move_entities', 'delta_mm'=>[1,0,0]) }
    @outer.locked = false
    copy = @model.copy_entity(@outer, @model.entities)
    [true,false].each do |dry|
      rejected('shared_edit_context') { call('move_entities', 'delta_mm'=>[1,0,0], 'dry_run'=>dry) }
    end
    assert_same @outer.definition, copy.definition
    assert_equal 0, @model.starts
  end

  def test_make_unique_nested_child_leaves_other_instances_unchanged
    copy = @model.copy_entity(@child, @parent.definition.entities)
    original = @child.definition
    call('make_unique')
    refute_same original, @child.definition
    assert_same original, copy.definition
    assert_preserved
    @model.undo
    assert_same original, @child.definition
  end

  def test_invalid_inputs_and_unsupported_commands_do_not_mutate
    [nil,'100',[100],['0'],%w[100 100],(1..33).map(&:to_s)].each do |path|
      rejected('invalid_arguments') { call('move_entities', 'target_path'=>path, 'delta_mm'=>[1,0,0]) }
    end
    rejected('invalid_arguments') { call('set_selection', 'mode'=>'replace') }
    assert_equal 0, @model.starts
  end

  def test_open_ui_context_and_singular_parent_are_rejected
    @model.active_path = [@outer]
    rejected('context_mismatch') { call('move_entities', 'expected_context'=>['100'], 'delta_mm'=>[1,0,0]) }
    @model.active_path = nil
    @outer.transformation = Geom::Transformation.new(Matrix[[0,0,0,0],[0,1,0,0],[0,0,1,0],[0,0,0,1]])
    rejected('invalid_transform') { call('move_entities', 'delta_mm'=>[1,0,0]) }
    assert_equal 0, @model.starts
  end

  def test_batch_steps_can_target_different_parents_without_leaking_context
    result = @executor.call('run_batch', 'expected_context'=>[], 'steps'=>[
      {'method'=>'update_entity_properties', 'arguments'=>{'target_path'=>%w[100 200], 'entity_ids'=>['300'], 'properties'=>{'name'=>'child'}}},
      {'method'=>'update_entity_properties', 'arguments'=>{'entity_ids'=>['100'], 'properties'=>{'name'=>'outer'}}}
    ])
    assert_equal 2, result['step_count']
    assert_equal 'child', @child.name
    assert_equal 'outer', @outer.name
    assert_equal 1, @model.commits
    @model.undo
    assert_equal 'block', @child.name
    assert_equal 'block', @outer.name
  end
end
