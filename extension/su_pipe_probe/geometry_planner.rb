# encoding: UTF-8
require 'json'
require 'securerandom'
module SUPipeProbe
  class PlannerError < StandardError
    attr_reader :code
    def initialize(code,message);@code=code;super(message);end
  end
  # No local numeric fallback. A bounded synchronous exchange keeps the native
  # command/Undo operation on one UI stack (no nested timers or event pumping).
  # Pure computation executes in the separate Pipe Probe worker process.
  module GeometryPlanner
    PROTOCOL='geometry/1'.freeze
    METHODS=%w[shape_project shape_spiral shape_bezier shape_profile shape_triangulate bezier_points offset_polygon arc_curve arc_three curve_points revolution sliding_window].freeze
    @retired=[]
    @wait_seconds=0.0
    class << self
      attr_reader :last_receipt,:wait_seconds
      def drain
        @retired.delete_if do |client|
          begin client.poll rescue StandardError;end
          client.state==:closed
        end
      end
      def call(method,*arguments)
        started=Process.clock_gettime(Process::CLOCK_MONOTONIC)
        raise PlannerError.new('invalid_arguments','Unsupported numeric planner') unless METHODS.include?(method)
        require_relative 'win_pipe'
        drain
        name=ENV['SUPIPE_TEST']=='1' ? '\\\\.\\pipe\\SketchUpCodexMcp.Test.Geometry.v1' : '\\\\.\\pipe\\SketchUpCodexMcp.Geometry.v1'
        client=PipeClient.new(name,1_048_576);client.connect
        id=SecureRandom.hex(16)
        client.send_message('v'=>1,'id'=>id,'planner_version'=>PROTOCOL,'method'=>method,'arguments'=>arguments)
        deadline=Process.clock_gettime(Process::CLOCK_MONOTONIC)+12.0
        loop do
          response=client.poll.first
          if response
            unless response['id']==id && response['planner_version']==PROTOCOL && response['backend']=='pipe_probe' && [true,false].include?(response['ok'])
              raise PlannerError.new('planner_protocol_mismatch','Numeric planner response does not match this request/version')
            end
            if !response['ok']
              code=response['code'].to_s
              code='planner_error' unless code.match(/\A[a-z][a-z0-9_]{0,63}\z/)
              raise PlannerError.new(code,response['message'].to_s[0,256])
            end
            raise PlannerError.new('planner_protocol_mismatch','Planner did not identify its isolated worker') unless response['worker_pid'].is_a?(Integer) && response['worker_pid']>0 && response['worker_pid']!=Process.pid
            validate_result(response['plan'])
            @last_receipt={'backend'=>'pipe_probe','planner_version'=>PROTOCOL,'method'=>method,'host_pid'=>response['host_pid'],'worker_pid'=>response['worker_pid'],'cache_hit'=>response['cache_hit']==true}
            return response['plan']
          end
          raise PlannerError.new('planner_timeout','Pipe Probe calculation timed out; no plan was applied') if Process.clock_gettime(Process::CLOCK_MONOTONIC)>deadline
          sleep(0.001)
        end
      rescue JSON::GeneratorError => error
        raise PlannerError.new('invalid_arguments','Planner input must contain finite JSON values')
      rescue PipeError,JSON::ParserError,LoadError => error
        raise PlannerError.new('planner_unavailable','Start matching Pipe Probe 0.18.0 or newer: '+error.message.to_s[0,140])
      ensure
        @wait_seconds+=Process.clock_gettime(Process::CLOCK_MONOTONIC)-started if started
        if client
          begin client.close rescue StandardError;end
          @retired<<client unless client.state==:closed
          drain
        end
      end
      def validate_result(value,depth=0,budget=[0])
        budget[0]+=1
        raise PlannerError.new('planner_invalid_result','Planner result budget exceeded') if depth>16 || budget[0]>200_000
        case value
        when Hash
          value.each { |key,v| raise PlannerError.new('planner_invalid_result','Invalid planner key') unless key.is_a?(String);validate_result(v,depth+1,budget) }
        when Array then value.each { |v| validate_result(v,depth+1,budget) }
        when Numeric
          raise PlannerError.new('planner_invalid_result','Planner produced nonfinite or excessive numbers') unless value.to_f.finite? && value.abs<=1e12
        when String
          raise PlannerError.new('planner_invalid_result','Planner produced excessive text') if value.length>256
        when TrueClass,FalseClass,NilClass
        else raise PlannerError.new('planner_invalid_result','Unsupported planner value')
        end
        value
      end
      private :validate_result
    end
  end
end
