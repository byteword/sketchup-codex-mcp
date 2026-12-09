# encoding: UTF-8
require_relative 'geometry_plan'
module SUPipeProbe
  # Deterministic millimeter plans, independent of native model mutations.
  module ShapePlan
    include GeometryPlan
    private
    def shape_budget
      fail_command('geometry_too_large','Shape calculation exceeded its time budget; reduce precision') if @shape_deadline && Process.clock_gettime(Process::CLOCK_MONOTONIC)>@shape_deadline
    end
    def shape_integer(value,lo,hi)
      fail_command('invalid_arguments','Precision/count must be a bounded integer') unless value.is_a?(Integer) && value.between?(lo,hi)
      value
    end
    def shape_area(poly)
      poly.each_index.inject(0.0) { |s,i| a,b=poly[i],poly[(i+1)%poly.length];s+a[0]*b[1]-a[1]*b[0] }*0.5
    end
    def shape_orient(a,b,c);(b[0]-a[0])*(c[1]-a[1])-(b[1]-a[1])*(c[0]-a[0]);end
    def shape_triangulate(points)
      _o,_u,_v,_n,xy,area=planar_polygon(points)
      indices=(0...points.length).to_a;indices.reverse! if area<0
      result=[]
      while indices.length>3
        shape_budget;ear=nil
        indices.each_with_index do |b,j|
          a,c=indices[(j-1)%indices.length],indices[(j+1)%indices.length]
          next if shape_orient(xy[a],xy[b],xy[c])<=1e-8
          occupied=indices.any? do |k|
            ![a,b,c].include?(k) && [[a,b],[b,c],[c,a]].all? { |u,v| shape_orient(xy[u],xy[v],xy[k])>=-1e-8 }
          end
          next if occupied
          ear=j;result<<[a,b,c];break
        end
        fail_command('invalid_geometry','Polygon cannot be triangulated; remove collinear or touching corners') unless ear
        indices.delete_at(ear)
      end
      result<<indices;result
    end
    def shape_clip(poly,a,b)
      result=[]
      poly.each_with_index do |p,i|
        q=poly[(i+1)%poly.length];dp=shape_orient(a,b,p);dq=shape_orient(a,b,q)
        result<<p if dp>=-1e-8
        if (dp>1e-8 && dq< -1e-8) || (dp< -1e-8 && dq>1e-8)
          result<<add(p,mul(sub(q,p),dp.to_f/(dp-dq)))
        end
      end
      result=result.each_with_object([]) { |p,out| out<<p if out.empty? || norm(sub(out.last,p))>1e-6 }
      result.pop if result.length>1 && norm(sub(result.first,result.last))<1e-6
      result
    end
    def shape_intersection(poly,clip)
      clip=clip.reverse if shape_area(clip)<0
      clip.each_index do |i|
        break if poly.empty?
        poly=shape_clip(poly,clip[i],clip[(i+1)%clip.length])
      end
      poly
    end
    def shape_mesh(polygons,closed=false)
      points=[];lookup={};faces=[]
      polygons.each do |poly|
        shape_budget if faces.length%64==0
        next if poly.length<3
        # Fan only convex fragments, quads, or explicitly supplied triangles.
        ids=poly.map do |p|
          fail_command('invalid_geometry','Non-finite or out-of-range generated coordinate') unless p.all? { |v| v.finite? && v.abs<=1e9 }
          key=p.map { |v| (v*100_000).round }
          lookup[key] ||= begin points<<p;points.length-1 end
        end
        (1...ids.length-1).each do |i|
          t=[ids[0],ids[i],ids[i+1]]
          fail_command('invalid_geometry','Precision creates a collapsed/tiny triangle; reduce segments or enlarge the shape') unless t.uniq.length==3 && norm(cross(sub(points[t[1]],points[t[0]]),sub(points[t[2]],points[t[0]])))>0.001
          faces<<t
        end
        fail_command('geometry_too_large','Shape budget is 8192 points / 8192 triangles') if points.length>8192 || faces.length>8192
      end
      fail_command('invalid_geometry','No surface was produced') if faces.empty?
      usage=Hash.new { |h,k| h[k]=[] };seen={}
      faces.each do |t|
        fail_command('invalid_geometry','Overlapping duplicate faces') if seen[t.sort];seen[t.sort]=true
        t.each_with_index { |a,i| b=t[(i+1)%3];usage[[a,b].sort]<<[a,b] }
      end
      fail_command('invalid_geometry','Non-manifold or inconsistent mesh') if usage.values.any? { |e| e.length>2 || e.length==2 && e[0]!=e[1].reverse }
      fail_command('invalid_geometry','Solid profile did not close') if closed && usage.values.any? { |e| e.length!=2 }
      if closed
        ref=points.first;volume=faces.inject(0.0) { |s,t| a,b,c=t.map { |i| sub(points[i],ref) };s+dot(a,cross(b,c))/6.0 }
        fail_command('invalid_geometry','Solid has zero volume') if volume.abs<0.001
        faces=faces.map(&:reverse) if volume<0
      end
      {'points'=>points,'triangles'=>faces,'closed'=>closed}
    end
    def shape_project(outline,mode,o,guide)
      fail_command('invalid_geometry','Plan outline must be horizontal in model XY') if outline.any? { |p| (p[2]-outline.first[2]).abs>0.001 }
      outline_tris=shape_triangulate(outline).map { |t| t.map { |i| outline[i] } }
      outline_tris.each { |t| t.reverse! if shape_area(t)<0 }
      polygons=[]
      if mode=='profile'
        axis=o.fetch('profile_axis','X');fail_command('invalid_arguments','profile_axis must be X or Y') unless %w[X Y].include?(axis)
        k=axis=='X' ? 0 : 1;side=1-k
        fail_command('invalid_geometry','Height guide must lie in the XZ or YZ section plane') unless guide.length>=2 && guide.all? { |p| (p[side]-guide.first[side]).abs<0.001 }
        guide=guide.reverse if guide.first[k]>guide.last[k]
        fail_command('invalid_geometry','Height guide must be strictly monotonic along its horizontal axis') unless guide.each_cons(2).all? { |a,b| b[k]-a[k]>0.01 }
        fail_command('projection_incomplete','Height guide does not cover the full outline') if outline.any? { |p| p[k]<guide.first[k]-1e-6 || p[k]>guide.last[k]+1e-6 }
        guide.each_cons(2) do |a,b|
          outline_tris.each do |t|
            shape_budget
            # Clip each footprint triangle at every height-profile break.
            if k==0
              poly=shape_clip(t,[a[0],1,0],[a[0],0,0]);poly=shape_clip(poly,[b[0],0,0],[b[0],1,0])
            else
              poly=shape_clip(t,[0,a[1],0],[1,a[1],0]);poly=shape_clip(poly,[1,b[1],0],[0,b[1],0])
            end
            next if poly.length<3 || shape_area(poly).abs<1e-6
            polygons<<poly.map { |p| [p[0],p[1],a[2]+(b[2]-a[2])*(p[k]-a[k])/(b[k]-a[k]).to_f] }
          end
        end
      else
        fail_command('invalid_arguments','Projection mode must be profile or surface') unless mode=='surface'
        fail_command('geometry_too_large','Target surface has more than 256 triangles') if guide.length>256
        projected=guide.map do |tri|
          n=cross(sub(tri[1],tri[0]),sub(tri[2],tri[0]));fail_command('unsupported_surface','Z projection cannot use a vertical/degenerate face') if n[2].abs<1e-8
          [tri,n]
        end
        outline_tris.each do |foot|
          pieces=[]
          projected.each do |tri,n|
            shape_budget;clip=shape_intersection(foot,tri)
            next if clip.length<3 || shape_area(clip).abs<1e-6
            # Reject layered/overlapping guides, including overlap balanced by a hole.
            fail_command('ambiguous_projection','Target faces overlap in Z projection; choose one continuous height surface') if pieces.any? { |p| hit=shape_intersection(clip,p);hit.length>=3 && shape_area(hit).abs>0.001 }
            pieces<<clip
            polygons<<clip.map { |p| [p[0],p[1],tri[0][2]-(n[0]*(p[0]-tri[0][0])+n[1]*(p[1]-tri[0][1]))/n[2]] }
          end
          area=pieces.inject(0.0) { |s,p| s+shape_area(p).abs }
          fail_command('projection_incomplete','Target surface does not cover the entire outline') if (area-shape_area(foot).abs).abs>[0.001,shape_area(foot).abs*1e-7].max
        end
      end
      direction=o.fetch('direction','both');fail_command('invalid_arguments','direction must be both, up or down') unless %w[both up down].include?(direction)
      if direction!='both'
        sign=direction=='up' ? 1 : -1
        fail_command('projection_direction','Part of the surface is behind the requested Z direction') if polygons.flatten(1).any? { |p| (p[2]-outline.first[2])*sign< -0.001 }
      end
      shape_mesh(polygons)
    end
    def shape_spiral(o)
      origin=vector(o.fetch('origin_mm',[0,0,0]));r0=finite_number(o.fetch('radius_start_mm',1000),0.1,1e6);r1=finite_number(o.fetch('radius_end_mm',r0),0.1,1e6)
      turns=finite_number(o.fetch('turns',1),0.01,20);start=finite_number(o.fetch('start_degrees',0),-360,360)*Math::PI/180
      hand=o.fetch('handedness','ccw');fail_command('invalid_arguments','handedness must be ccw or cw') unless %w[ccw cw].include?(hand)
      kind=o.fetch('kind','curve');fail_command('invalid_arguments','Unknown spiral kind') unless %w[curve ribbon stairs thread].include?(kind)
      fail_command('invalid_arguments','Choose pitch_mm or slope_degrees, not both') if o.key?('pitch_mm') && o.key?('slope_degrees')
      pitch=finite_number(o.fetch('pitch_mm',0),-1e6,1e6);slope=finite_number(o.fetch('slope_degrees',0),-80,80)*Math::PI/180
      n=(turns*shape_integer(o.fetch('segments_per_turn',48),8,256)).ceil
      n=shape_integer(o.fetch('steps',16),1,512) if kind=='stairs'
      fail_command('geometry_too_large','Spiral is limited to 2048 longitudinal segments') if n>2048
      angle=turns*2*Math::PI;dr=(r1-r0)/angle;sign=hand=='ccw' ? 1 : -1
      arc=lambda do |t|
        if dr.abs<1e-9;r0*t
        else
          primitive=lambda { |r| 0.5*(r*Math.sqrt(r*r+dr*dr)+dr*dr*Math.log(r+Math.sqrt(r*r+dr*dr))) }
          (primitive.call(r0+dr*t)-primitive.call(r0))/dr
        end
      end
      frames=(0..n).map do |i|
        t=angle*i/n;a=start+sign*t;r=r0+dr*t;z=o.key?('slope_degrees') ? arc.call(t)*Math.tan(slope) : pitch*t/(2*Math::PI)
        [a,r,z]
      end
      locate=lambda { |f,radial,height| a,r,z=f;[origin[0]+(r+radial)*Math.cos(a),origin[1]+(r+radial)*Math.sin(a),origin[2]+z+height] }
      loop_closed=(turns-1).abs<1e-9 && (r1-r0).abs<1e-6 && frames.last[2].abs<1e-6
      fail_command('invalid_geometry','A flat repeated circle is not a non-overlapping spiral; change radius or rise') if turns>1 && (r1-r0).abs<1e-6 && frames.last[2].abs<1e-6
      return {'points'=>frames.map { |f| locate.call(f,0,0) },'curve'=>true,'closed'=>false} if kind=='curve'
      width=finite_number(o.fetch('width_mm',300),0.1,1e6)
      thickness=finite_number(o.fetch('thickness_mm',0),0,1e6)
      if kind=='stairs'
        fail_command('invalid_geometry','Each tread must span less than 180 degrees; increase steps') if angle/n>=Math::PI
        thickness=finite_number(o.fetch('thickness_mm',40),0.1,1e6)
        fail_command('invalid_geometry','Stair treads overlap or have zero rise; thickness must be less than each rise') unless frames.each_cons(2).all? { |a,b| (b[2]-a[2]).abs>thickness+0.01 }
        fail_command('invalid_geometry','Stair width crosses the Z axis') if [r0,r1].min<=width/2+0.01
        count=shape_integer(o.fetch('tread_segments',4),1,16);parts=[]
        frames.each_cons(2).with_index do |(a,b),i|
          ring=(0..count).map { |j| f=[a[0]+(b[0]-a[0])*j/count,a[1]+(b[1]-a[1])*j/count,b[2]];[locate.call(f,-width/2,0),locate.call(f,width/2,0)] }
          polys=[]
          ring.each_cons(2) do |u,v|
            top=[u[0],u[1],v[1],v[0]];polys<<top;polys<<top.reverse.map { |p| add(p,[0,0,-thickness]) }
          end
          boundary=ring.map(&:first)+ring.reverse.map(&:last)
          boundary.each_with_index { |p,j| q=boundary[(j+1)%boundary.length];polys<<[p,q,add(q,[0,0,-thickness]),add(p,[0,0,-thickness])] }
          parts<<shape_mesh(polys,true)
        end
        fail_command('geometry_too_large','Staircase exceeds 8192 triangles') if parts.inject(0) { |s,p| s+p['triangles'].length }>8192
        return {'parts'=>parts,'closed'=>true}
      end
      section=o['section_mm']
      if section
        fail_command('invalid_arguments','section_mm needs 2..16 radial/Z pairs') unless section.is_a?(Array) && section.length.between?(2,16) && section.all? { |p| p.is_a?(Array) && p.length==2 }
        section=section.map { |p| p.map { |v| finite_number(v,-1e6,1e6) } }
      elsif kind=='thread'
        depth=finite_number(o.fetch('thread_depth_mm',20),0.1,1e6);height=finite_number(o.fetch('thread_height_mm',pitch.abs*0.6),0.1,1e6)
        section=[[0,-height/2],[depth,0],[0,height/2]]
      else
        bank=finite_number(o.fetch('cross_slope_degrees',0),-80,80)*Math::PI/180
        section=[[-width/2,-width/2*Math.tan(bank)],[width/2,width/2*Math.tan(bank)]]
      end
      closed=kind=='thread' || thickness>0
      fail_command('invalid_geometry','Section crosses the rotation axis') if section.any? { |r,_| [r0,r1].min+r<=0.01 }
      if kind=='ribbon' && thickness>0;section+=section.reverse.map { |r,z| [r,z-thickness] };end
      cap=closed ? shape_triangulate(section.map { |r,z| [r,0,z] }) : nil
      height_range=section.map(&:last).max-section.map(&:last).min
      if turns>=1 && !loop_closed
        radial_clear=(r1-r0).abs/turns
        radial_width=section.map(&:first).max-section.map(&:first).min
        min_rise=frames.each_cons(2).map { |a,b| (b[2]-a[2]).abs }.min*n/turns
        fail_command('invalid_geometry','Adjacent spiral turns overlap; increase pitch/radial growth or reduce the section') if radial_clear<radial_width+0.01 && min_rise<=height_range+0.01
      end
      rings=frames.map { |f| section.map { |r,z| locate.call(f,r,z) } };polys=[]
      rings.each_cons(2) do |a,b|
        (closed ? section.length : section.length-1).times do |j|
          k=(j+1)%section.length;polys<<[a[j],a[k],b[k]];polys<<[a[j],b[k],b[j]]
        end
      end
      if closed && !loop_closed
        # Cap orientation follows the section's own winding, not ear-clip orientation.
        cap.each do |t|
          nrm=cross(sub(section[t[1]],section[t[0]]).push(0),sub(section[t[2]],section[t[0]]).push(0))[2]
          t=t.reverse if nrm*shape_area(section)<0
          polys<<t.reverse.map { |j| rings.first[j] };polys<<t.map { |j| rings.last[j] }
        end
      end
      shape_mesh(polys,closed)
    end
    def shape_bezier(kind,control,o)
      if kind=='curve'
        count=shape_integer(o.fetch('segments',48),2,2048);points=bezier_points(control,count)
        fail_command('invalid_geometry','Bezier curve collapses at the requested precision') if points.each_cons(2).any? { |a,b| norm(sub(a,b))<0.01 }
        return {'points'=>points,'curve'=>true,'closed'=>false}
      end
      fail_command('invalid_arguments','Bezier kind must be curve or surface') unless kind=='surface'
      fail_command('invalid_arguments','Control grid must be rectangular, 2..8 rows and columns') unless control.length.between?(2,8) && control.first.length.between?(2,8) && control.all? { |row| row.length==control.first.length }
      nu=shape_integer(o.fetch('segments_u',16),1,64);nv=shape_integer(o.fetch('segments_v',16),1,64)
      rows=control.map { |row| bezier_points(row,nu) }
      grid=(0..nu).map { |i| bezier_points(rows.map { |row| row[i] },nv) }
      polys=[]
      nu.times do |i|
        nv.times do |j|
          polys<<[grid[i][j],grid[i+1][j],grid[i+1][j+1]]
          polys<<[grid[i][j],grid[i+1][j+1],grid[i][j+1]]
        end
      end
      shape_mesh(polys)
    end
  end
end
