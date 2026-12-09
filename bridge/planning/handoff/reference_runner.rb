# encoding: UTF-8
require 'json'
require_relative 'reference_ruby/shape_plan'
# Offline porting oracle only. This file is never loaded by the extension or
# compiled into Pipe Probe. No SketchUp model / UI API is needed.
module ProbePlanningReference
  class Error < StandardError
    attr_reader :code
    def initialize(code,message);@code=code;super(message);end
  end
  class Runner
    include SUPipeProbe::ShapePlan
    def fail_command(code,message);raise Error.new(code,message);end
    def finite_number(v,lo,hi)
      fail_command('invalid_arguments','Number outside supported range') unless v.is_a?(Numeric) && v.to_f.finite? && v>=lo && v<=hi
      v.to_f
    end
    def numeric_triple(args,key,lo,hi)
      v=args[key];fail_command('invalid_arguments','Expected bounded numeric triple') unless v.is_a?(Array) && v.length==3
      v.map { |x| finite_number(x,lo,hi) }
    end
    def evaluate(row)
      method=row.fetch('method')
      raise ArgumentError,'Unsupported reference method' unless %w[shape_project shape_spiral shape_bezier].include?(method)
      @shape_deadline=Process.clock_gettime(Process::CLOCK_MONOTONIC)+6
      {'ok'=>true,'plan'=>send(method,*row.fetch('arguments'))}
    rescue Error => error
      {'ok'=>false,'code'=>error.code}
    ensure
      @shape_deadline=nil
    end
  end
end
if __FILE__ == $0
  rows=JSON.parse(File.read(File.join(__dir__,'fixtures/inputs.json'),:encoding=>'UTF-8'))
  output=rows.map { |row| row.merge('expected'=>ProbePlanningReference::Runner.new.evaluate(row)) }
  File.write(File.join(__dir__,'fixtures/golden.json'),JSON.pretty_generate(output)+"\n",:encoding=>'UTF-8')
  puts 'Exported '+output.length.to_s+' reference cases'
end
