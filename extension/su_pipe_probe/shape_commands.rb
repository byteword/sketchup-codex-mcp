# encoding: UTF-8
require_relative 'shape_plan'
module SUPipeProbe
  module ShapeCommands
    include ShapePlan
    private
    def shape_entity(path)
      ids(path,32)
      collection=@model.entities;transform=Geom::Transformation.new;entity=nil
      path.each_with_index do |id,i|
        entity=@model.find_entity_by_persistent_id(id.to_i)
        fail_command('source_path_mismatch','Source path is stale or has the wrong parent; rediscover it') unless entity && entity.valid? && entity.parent==collection.parent
        if i<path.length-1
          fail_command('source_path_mismatch','Intermediate source path must be a group/component') unless %w[Group ComponentInstance].include?(entity.typename)
          transform=invertible(transform*entity.transformation);collection=entity.definition.entities
        end
      end
      [entity,transform]
    end
    def shape_face(path)
      e,t=shape_entity(path)
      fail_command('unsupported_source','Source must be a face without holes, at most 64 corners') unless e.typename=='Face' && e.loops.length==1 && e.outer_loop.vertices.length.between?(3,64)
      e.outer_loop.vertices.map { |v| v.position.transform(t).to_a.map { |n| n*25.4 } }
    end
    def shape_chain(paths,closed)
      fail_command('invalid_arguments','Provide 1..64 source edge paths') unless paths.is_a?(Array) && paths.length.between?(1,64) && paths.uniq.length==paths.length
      pairs=paths.map do |p|
        e,t=shape_entity(p);fail_command('unsupported_source','Control/outline paths must identify edges') unless e.typename=='Edge'
        [e.start.position,e.end.position].map { |v| v.transform(t).to_a.map { |n| n*25.4 } }
      end
      key=lambda { |p| p.map { |v| (v*100_000).round } }
      vertices={};adj=Hash.new { |h,k| h[k]=[] }
      pairs.each_with_index { |pair,i| pair.each { |p| k=key.call(p);vertices[k]=p;adj[k]<<i } }
      ends=adj.keys.select { |k| adj[k].length==1 }
      fail_command('invalid_geometry','Edges must form one unbranched open chain or closed outline') unless adj.values.all? { |v| v.length.between?(1,2) } && (closed ? ends.empty? : ends.length==2)
      start=closed ? key.call(pairs.first.first) : (ends.include?(key.call(pairs.first.first)) ? key.call(pairs.first.first) : ends.min)
      used={};points=[vertices[start]];cursor=start
      loop do
        next_edge=adj[cursor].find { |i| !used[i] };break unless next_edge
        used[next_edge]=true;pair=pairs[next_edge];cursor=key.call(pair.find { |p| key.call(p)!=cursor } || pair.first);points<<vertices[cursor]
      end
      fail_command('invalid_geometry','Disconnected edges or duplicate geometry') unless used.length==pairs.length && (!closed || cursor==start)
      points.pop if closed
      points
    end
    def shape_outline(o)
      keys=%w[outline_mm outline_path outline_paths].select { |k| o.key?(k) }
      fail_command('invalid_arguments','Choose exactly one outline_mm, outline_path face, or outline_paths closed edges') unless keys.length==1
      case keys.first
      when 'outline_mm' then point_list(o['outline_mm'],3,64)
      when 'outline_path' then shape_face(o['outline_path'])
      else shape_chain(o['outline_paths'],true)
      end
    end
    def shape_profile(o)
      keys=%w[profile_mm profile_paths profile_path].select { |k| o.key?(k) }
      fail_command('invalid_arguments','Choose profile_mm, profile_paths edges, or profile_path vertical face') unless keys.length==1
      return point_list(o['profile_mm'],2,64) if keys.first=='profile_mm'
      return shape_chain(o['profile_paths'],false) if keys.first=='profile_paths'
      {'profile_face'=>shape_face(o['profile_path'])}
    end

    def shape_validate_plan(plan)
      fail_command('planner_invalid_result','Expected a bounded numeric shape plan') unless plan.is_a?(Hash)
      parts=plan['parts'] || [plan]
      fail_command('planner_invalid_result','Invalid planned parts') unless parts.is_a?(Array) && parts.length.between?(1,512)
      total_points=0;total_faces=0
      parts.each do |part|
        fail_command('planner_invalid_result','Invalid planned part') unless part.is_a?(Hash) && [true,false].include?(part['closed'])
        points=part['points']
        fail_command('planner_invalid_result','Invalid planned coordinates') unless points.is_a?(Array) && points.length.between?(2,8192) && points.all? { |p| p.is_a?(Array) && p.length==3 && p.all? { |v| v.is_a?(Numeric) && v.to_f.finite? && v.abs<=1e9 } }
        total_points+=points.length
        if part['curve']
          fail_command('planner_invalid_result','Invalid curve plan') unless part['curve']==true && !part.key?('triangles') && !part['closed']
        else
          triangles=part['triangles']
          fail_command('planner_invalid_result','Invalid planned indices') unless triangles.is_a?(Array) && triangles.length.between?(1,8192) && triangles.all? { |t| t.is_a?(Array) && t.length==3 && t.uniq.length==3 && t.all? { |i| i.is_a?(Integer) && i.between?(0,points.length-1) } }
          total_faces+=triangles.length
        end
      end
      fail_command('geometry_too_large','Planner output exceeds native application budget') if total_points>8192 || total_faces>8192
    end
    def shape_build(args,dry,method)
      fail_command('context_mismatch','Shape tools require the UI model root; use target_path for nested output') unless (@model.active_path || []).empty?
      editable([]);name=label(args['name']);o=args['options'];fail_command('invalid_arguments','options must be an object') unless o.is_a?(Hash)
      plan=case method
      when 'project_surface'
        options(args,[],%w[mode outline_mm outline_path outline_paths profile_axis profile_mm profile_path profile_paths surface_paths surface_triangles_mm direction smooth material])
        mode=o.fetch('mode','profile');outline=shape_outline(o)
        guide=if mode=='profile'
          fail_command('invalid_arguments','Profile mode cannot include surface targets') if o.key?('surface_paths') || o.key?('surface_triangles_mm')
          shape_profile(o)
        else
          fail_command('invalid_arguments','Surface mode cannot include profile sources') if %w[profile_axis profile_mm profile_path profile_paths].any? { |k| o.key?(k) }
          fail_command('invalid_arguments','Choose surface_paths or surface_triangles_mm') unless %w[surface_paths surface_triangles_mm].count { |k| o.key?(k) }==1
          if o.key?('surface_paths')
            paths=o['surface_paths'];fail_command('invalid_arguments','Provide 1..64 target face paths') unless paths.is_a?(Array) && paths.length.between?(1,64) && paths.uniq.length==paths.length
            {'surface_faces'=>paths.map { |path| shape_face(path) }}
          else
            list=o['surface_triangles_mm'];fail_command('invalid_arguments','Provide 1..256 target triangles') unless list.is_a?(Array) && list.length.between?(1,256)
            list.map { |t| point_list(t,3,3) }
          end
        end
        shape_project(outline,mode,o,guide)
      when 'create_spiral'
        options(args,[],%w[kind origin_mm radius_start_mm radius_end_mm turns start_degrees handedness pitch_mm slope_degrees segments_per_turn width_mm thickness_mm cross_slope_degrees section_mm steps tread_segments thread_depth_mm thread_height_mm smooth material])
        shape_spiral(o)
      when 'create_bezier'
        options(args,[],%w[kind control_points_mm control_paths control_grid_mm control_rows reverse segments segments_u segments_v smooth material])
        kind=o.fetch('kind','curve')
        fail_command('invalid_arguments','reverse must be boolean') if o.key?('reverse') && ![true,false].include?(o['reverse'])
        if kind=='curve'
          fail_command('invalid_arguments','Curve requires one control_points_mm or control_paths input') unless %w[control_points_mm control_paths].count { |k| o.key?(k) }==1 && !o.key?('control_grid_mm') && !o.key?('control_rows')
          control=o.key?('control_points_mm') ? point_list(o['control_points_mm'],2,16) : shape_chain(o['control_paths'],false)
          fail_command('invalid_arguments','Bezier supports at most 16 curve control points') if control.length>16
          control.reverse! if o['reverse']
        else
          fail_command('invalid_arguments','Surface requires one control_grid_mm or control_rows input') unless %w[control_grid_mm control_rows].count { |k| o.key?(k) }==1 && !o.key?('control_points_mm') && !o.key?('control_paths')
          rows=o[o.key?('control_grid_mm') ? 'control_grid_mm' : 'control_rows'];fail_command('invalid_arguments','Provide 2..8 control rows') unless rows.is_a?(Array) && rows.length.between?(2,8)
          control=rows.map { |row| o.key?('control_grid_mm') ? point_list(row,2,8) : shape_chain(row,false) }
          control.reverse! if o['reverse']
        end
        shape_bezier(kind,control,o)
      end
      @shape_deadline=Process.clock_gettime(Process::CLOCK_MONOTONIC)+6.0
      shape_validate_plan(plan)
      smooth=o.fetch('smooth',true);fail_command('invalid_arguments','smooth must be boolean') unless [true,false].include?(smooth)
      material=material_value(o['material']) if o.key?('material')
      parts=plan['parts'] || [plan];face_count=parts.inject(0) { |s,p| s+(p['triangles'] || []).length };point_count=parts.inject(0) { |s,p| s+p['points'].length }
      all_points=parts.flat_map { |p| p['points'] };origin=all_points.first
      fail_command('invalid_geometry','Generated coordinates exceed supported bounds') unless all_points.all? { |p| p.all? { |n| n.finite? && n.abs<=1e9 } }
      if plan['curve']
        fail_command('invalid_geometry','Curve segments are below 0.01mm; reduce precision') if plan['points'].each_cons(2).any? { |a,b| norm(sub(a,b))<0.01 }
      end
      bounds={'min'=>(0..2).map { |i| all_points.map { |p| p[i] }.min },'max'=>(0..2).map { |i| all_points.map { |p| p[i] }.max }}
      data=checked('dry_run'=>dry,'undoable'=>!dry,'method'=>method,'planned'=>{'point_count'=>point_count,'triangle_count'=>face_count,'part_count'=>parts.length,'closed'=>plan['closed'],'bounds_mm'=>bounds,'sampled_points_mm'=>plan['curve'] && point_count<=128 ? plan['points'] : nil},'source_geometry_preserved'=>true)
      data['calculation']=GeometryPlanner.last_receipt
      return data if dry
      edit=invertible(edit_transform)
      operation('Create '+name) do
        group=edit_entities.add_group;validate_created(group,'Group',[]);group.name=name;group.layer=@model.layers[0];group.material=material if material
        parts.each_with_index do |part,index|
          piece=plan['parts'] ? group.entities.add_group : group
          if piece!=group;piece.name='Tread '+(index+1).to_s;piece.layer=@model.layers[0];end
          collection=piece.entities
          local=part['points'].map { |p| sub(p,origin).map { |n| n/25.4 } }
          if part['curve']
            edges=collection.add_curve(local)
            fail_command('geometry_failed','Native curve did not retain the requested segments') unless edges && edges.length==local.length-1 && collection.count { |e| e.typename=='Edge' }==edges.length && collection.none? { |e| e.typename=='Face' }
          else
            made=[]
            part['triangles'].each_with_index do |tri,j|
              shape_budget if j%32==0
              face=collection.add_face(tri.map { |i| local[i] })
              fail_command('geometry_failed','Native face creation failed or merged unexpected topology') unless face && face.valid? && !made.include?(face)
              normal=cross(sub(local[tri[1]],local[tri[0]]),sub(local[tri[2]],local[tri[0]]));face.reverse! if dot(face.normal.to_a,normal)<0
              made<<face
            end
            fail_command('postcondition_failed','Native surface topology differs from plan') unless made.all?(&:valid?) && collection.count { |e| e.typename=='Face' }==part['triangles'].length
            fail_command('geometry_failed','Native solid is not closed') if part['closed'] && !piece.manifold?
            collection.each do |e|
              next unless e.typename=='Edge' && e.faces.length==2
              # Keep sharp profile and tread corners; soften only small facets.
              soft=smooth && dot(unit(e.faces[0].normal.to_a),unit(e.faces[1].normal.to_a))>Math.cos(Math::PI/6)
              e.soft=soft;e.smooth=soft
            end
          end
          collection.each { |e| e.layer=@model.layers[0] }
        end
        group.transformation=edit.inverse*Geom::Transformation.translation(origin.map { |n| n/25.4 })
        data.merge('created'=>[instance_snapshot(group,edit)])
      end
    ensure
      @shape_deadline=nil
    end
  end
end
