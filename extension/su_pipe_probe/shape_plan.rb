# encoding: UTF-8
require_relative 'geometry_plan'
require_relative 'geometry_planner'
module SUPipeProbe
  # Native validation / API adapter only. Numeric plans come from Pipe Probe.
  module ShapePlan
    include GeometryPlan
    private
    def shape_budget
      fail_command('geometry_too_large','Native shape application exceeded its time budget; reduce precision') if @shape_deadline && Process.clock_gettime(Process::CLOCK_MONOTONIC)>@shape_deadline
    end
    def shape_area(poly)
      poly.each_index.inject(0.0) { |s,i| a,b=poly[i],poly[(i+1)%poly.length];s+a[0]*b[1]-a[1]*b[0] }*0.5
    end
    %w[shape_project shape_spiral shape_bezier shape_triangulate].each do |method|
      define_method(method) do |*args|
        planner_call(method,*args)
      end
      private method
    end
  end
end
