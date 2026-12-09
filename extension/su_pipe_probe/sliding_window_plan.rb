# encoding: UTF-8
require_relative 'geometry_planner'
module SUPipeProbe
  class SlidingWindowPlan
    INPUT_KEYS=%w[width_mm height_mm depth_mm frame_width_mm sash_width_mm glass_thickness_mm overlap_mm open_fraction open_sash].freeze
    def self.build(args)
      GeometryPlanner.call('sliding_window',args.select { |key,_| INPUT_KEYS.include?(key) })
    rescue PlannerError => error
      raise CommandError.new(error.code,error.message)
    end
    def self.volume(mesh)
      reference=mesh['points'].first; sum=0.0
      mesh['faces'].each do |f|
        a=mesh['points'][f.first].zip(reference).map { |x,r| x-r }
        f.drop(1).each_cons(2) do |j,k|
          b=mesh['points'][j].zip(reference).map { |x,r| x-r }; c=mesh['points'][k].zip(reference).map { |x,r| x-r }
          sum+=(a[0]*(b[1]*c[2]-b[2]*c[1])+a[1]*(b[2]*c[0]-b[0]*c[2])+a[2]*(b[0]*c[1]-b[1]*c[0]))/6
        end
      end
      sum
    end
    def self.orient(mesh); mesh['faces'].map!(&:reverse) if volume(mesh)<0; end
    def self.validate_mesh(mesh)
      points,faces=mesh.values_at('points','faces')
      raise ArgumentError,'Recipe geometry budget exceeded' if points.length>256 || faces.length>256 || faces.inject(0) { |s,f| s+f.length }>2048
      edges=Hash.new { |hash,key| hash[key]=[] }
      faces.each do |face|
        raise ArgumentError,'Recipe has invalid face indices' unless face.uniq.length==face.length && face.all? { |i| i.is_a?(Integer) && i.between?(0,points.length-1) }
        face.each_index { |i| a,b=face[i],face[(i+1)%face.length]; edges[[a,b].sort]<<[a,b] }
      end
      raise ArgumentError,'Recipe mesh is not consistently closed' unless edges.values.all? { |e| e.length==2 && e[0]==e[1].reverse } && volume(mesh)>0.001
      raise ArgumentError,'Recipe role count mismatch' if mesh['roles'] && mesh['roles'].length!=faces.length
      true
    end
  end
end
