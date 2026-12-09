# encoding: UTF-8
require 'minitest/autorun'
require_relative 'support/component_double'
require_relative '../extension/su_pipe_probe/command_executor'
class PlannerBoundaryTest < Minitest::Test
  def setup
    @model=SketchupDouble::Model.new
    @executor=SUPipeProbe::CommandExecutor.new(@model)
  end
  def spiral
    @executor.call('create_spiral',{'name'=>'Boundary','expected_context'=>[],'options'=>{'kind'=>'ribbon','width_mm'=>200,'pitch_mm'=>1000}})
  end
  def test_unavailable_worker_never_falls_back_or_opens_an_operation
    failure=lambda { |*_| raise SUPipeProbe::PlannerError.new('planner_unavailable','No host') }
    SUPipeProbe::GeometryPlanner.stub(:call,failure) do
      error=assert_raises(SUPipeProbe::CommandError) { spiral }
      assert_equal 'planner_unavailable',error.code
    end
    assert_equal 0,@model.starts;assert_empty @model.entities.to_a
  end
  def test_corrupt_triangle_is_rejected_before_native_mutation
    corrupt={'kind'=>'mesh','points'=>[[0,0,0],[10,0,0],[0,10,0]],'triangles'=>[[0,1,400]],'closed'=>false}
    SUPipeProbe::GeometryPlanner.stub(:call,corrupt) do
      error=assert_raises(SUPipeProbe::CommandError) { spiral }
      assert_equal 'planner_invalid_result',error.code
    end
    assert_equal 0,@model.starts;assert_empty @model.entities.to_a
  end
  def test_nonfinite_result_is_rejected
    error=assert_raises(SUPipeProbe::PlannerError) { SUPipeProbe::GeometryPlanner.send(:validate_result,{'points'=>[Float::INFINITY]}) }
    assert_equal 'planner_invalid_result',error.code
  end
end
