# encoding: UTF-8
require 'minitest/autorun'
require_relative 'support/component_double'
require_relative '../extension/su_pipe_probe/command_executor'
class DynamicComponentsTest < Minitest::Test
  class Engine
    attr_accessor :fail
    attr_reader :calls
    def initialize;@calls=[];end
    def redraw(entity,progress=false)
      @calls<<[entity,progress]
      entity.set_attribute('dynamic_attributes','computed',42)
      raise 'Injected engine failure after mutation' if @fail
    end
  end
  def setup
    @model=SketchupDouble::Model.new;@root=@model.add(100,'ComponentInstance')
    @child=@model.add_child(@root,200,'ComponentInstance')
    @executor=SUPipeProbe::CommandExecutor.new(@model)
    @old_observer=defined?($dc_observers) ? $dc_observers : nil
    @engine=Engine.new;$dc_observers=Struct.new(:get_latest_class).new(@engine)
  end
  def teardown;$dc_observers=@old_observer;end
  def call(action,fields={})
    @executor.call('dynamic_component',{'expected_context'=>[],'instance_path'=>['100'],'action'=>action}.merge(fields))
  end
  def value(entity,key);entity.get_attribute('dynamic_attributes',key);end
  def reject(code)
    error=assert_raises(SUPipeProbe::CommandError) { yield };assert_equal code,error.code
  end
  def test_values_convert_mm_to_inches_redraw_and_single_undo
    call('set_values','updates'=>[{'name'=>'LenX','value'=>254}])
    assert_equal 10,value(@root,'lenx')
    assert_equal [[@root,false]],@engine.calls
    assert_equal 42,value(@root,'computed')
    assert_equal 1,@model.commits
    @model.undo
    assert_nil value(@root,'lenx')
    assert_nil value(@root,'computed')
  end
  def test_formula_storage_preserves_expression_units_and_requires_explicit_literal_change
    call('set_formulas','storage'=>'definition','updates'=>[{'name'=>'LenX','formula'=>'=parent!width-2*thickness','formula_units'=>'CENTIMETERS'}])
    assert_equal 'parent!width-2*thickness',value(@root.definition,'_lenx_formula')
    reject('formula_driven_attribute') { call('set_values','updates'=>[{'name'=>'LenX','value'=>100}]) }
    call('set_formulas','storage'=>'definition','updates'=>[{'name'=>'LenX','formula'=>nil}])
    call('set_values','updates'=>[{'name'=>'LenX','value'=>100}])
  end
  def test_create_dynamic_configuration_and_nested_repeating_parts
    call('create','storage'=>'definition','updates'=>[
      {'name'=>'width','kind'=>'length','value'=>1200,'access'=>'TEXTBOX','label'=>'폭'},
      {'name'=>'finish','kind'=>'string','value'=>'oak','options'=>[{'label'=>'밝은 목재','value'=>'oak'},{'label'=>'White & blue','value'=>'white'}]},
      {'path'=>['200'],'name'=>'Copies','value'=>4},
      {'path'=>['200'],'name'=>'X','formula'=>'COPY*parent!spacing','formula_units'=>'INCHES'}])
    assert_in_delta 1200/25.4,value(@root.definition,'width'),1e-6
    assert_equal 'TEXTBOX',value(@root.definition,'_width_access')
    assert_equal 'LIST',value(@root.definition,'_finish_access')
    assert_equal '&%uBC1D%uC740%20%uBAA9%uC7AC=oak&White%20%26%20blue=white&',value(@root.definition,'_finish_options')
    assert_equal 4,value(@child.definition,'copies')
    assert_equal 'COPY*parent!spacing',value(@child.definition,'_x_formula')
    assert_equal 1,value(@root.definition,'_hasbehaviors')
  end
  def test_read_effective_values_and_depth_limits_are_read_only
    @root.definition.set_attribute('dynamic_attributes','width',10)
    @root.set_attribute('dynamic_attributes','width',20)
    read=SUPipeProbe::DynamicComponentReader.new(@model)
    result=read.call('instance_path'=>['100'],'max_depth'=>0)
    assert_equal 20,result['items'][0]['effective_attributes']['width']
    assert result['truncated']
    assert_equal 1,result['items'].length
    assert result['engine']['available']
    assert_equal 0,@model.starts
    assert_empty @engine.calls
  end
  def test_preview_does_not_create_attributes_or_redraw
    result=call('set_values','updates'=>[{'name'=>'width','value'=>25.4,'kind'=>'length'}],'dry_run'=>true)
    assert result['dry_run']
    assert_nil @root.attribute_dictionary('dynamic_attributes',false)
    assert_empty @engine.calls
    assert_equal 0,@model.starts
  end
  def test_engine_unavailable_and_storage_only_mode
    $dc_observers=nil
    reject('dynamic_engine_unavailable') { call('set_values','updates'=>[{'name'=>'width','value'=>100}]) }
    call('set_values','redraw'=>false,'updates'=>[{'name'=>'width','value'=>100}])
    assert_equal 100,value(@root,'width')
  end
  def test_engine_failure_rolls_back_attributes_and_definition_metadata
    @engine.fail=true
    assert_raises(RuntimeError) { call('create','storage'=>'definition','updates'=>[{'name'=>'width','value'=>100}]) }
    assert_nil value(@root.definition,'width')
    assert_nil value(@root.definition,'_hasbehaviors')
    assert_nil value(@root,'computed')
    assert_equal 1,@model.aborts
  end
  def test_shared_definition_requires_explicit_scope_and_checks_locked_instances
    copy=@model.copy_entity(@root,@model.entities)
    fields={'storage'=>'definition','updates'=>[{'name'=>'width','value'=>100}]}
    reject('shared_definition') { call('set_values',fields) }
    call('set_values',fields.merge('affect_all_instances'=>true))
    assert_equal 100,value(copy.definition,'width')
    copy.locked=true
    reject('locked_context') { call('set_values',fields.merge('affect_all_instances'=>true)) }
  end
  def test_bad_updates_are_rejected_before_mutation
    [ {'name'=>'_private','value'=>1}, {'name'=>'x','value'=>Float::NAN},
      {'name'=>'Copies','value'=>1001}, {'name'=>'x','value'=>1,'formula'=>'2'} ].each do |update|
      reject('invalid_arguments') { call('set_values','updates'=>[update]) }
    end
    reject('invalid_arguments') { call('set_formulas','updates'=>[{'name'=>'x','formula'=>'1','formula_units'=>'METERS'}]) }
    assert_equal 0,@model.starts
  end
  def test_shared_nested_definition_redraws_other_containing_assemblies
    other=@model.add(300,'ComponentInstance')
    reused=@model.add_child(other,400,'ComponentInstance')
    reused.definition=@child.definition
    call('set_values','storage'=>'definition','affect_all_instances'=>true,'updates'=>[{'path'=>['200'],'name'=>'width','value'=>100}])
    assert_equal [@root,other],@engine.calls.map(&:first)
  end
  def test_type_validation_unicode_options_and_boolean_storage
    reject('invalid_arguments') { call('configure','storage'=>'definition','updates'=>[{'name'=>'width','kind'=>'length','options'=>[{'label'=>'Bad','value'=>'abc'}]}]) }
    reject('invalid_arguments') { call('set_formulas','updates'=>[{'name'=>'x','formula'=>'='}]) }
    call('set_values','updates'=>[{'name'=>'hidden','kind'=>'boolean','value'=>true}])
    assert_equal 1,value(@root,'hidden')
    assert_equal '%uD83D%uDE42%26%3D',@executor.send(:dynamic_option_escape,'🙂&=')
  end
  def test_redraw_rejects_locked_descendant_before_writing_parent_values
    @child.locked=true
    reject('locked_context') { call('set_values','updates'=>[{'name'=>'width','value'=>100}]) }
    assert_equal 0,@model.starts
    assert_empty @engine.calls
  end
  def test_dynamic_redraw_cannot_run_inside_atomic_batch
    reject('invalid_arguments') { @executor.call('run_batch','expected_context'=>[],'steps'=>[{'method'=>'dynamic_component','arguments'=>{'instance_path'=>['100'],'action'=>'redraw'}}]) }
    assert_empty @engine.calls
  end
end
