# encoding: UTF-8
module SUPipeProbe
  module ComponentEdit
    private

    def component_partition(entities)
      fail_command('unsupported_entity', 'Partition accepts components sharing one definition') unless entities.all? { |e| e.typename == 'ComponentInstance' } && entities.map(&:definition).uniq.length == 1
      original = entities.first.definition
      if original.instances.any? { |e| !entities.include?(e) }
        entities.first.make_unique
        fresh = entities.first.definition
        fail_command('postcondition_failed', 'Partition did not create an independent definition') if fresh == original
        entities.drop(1).each { |e| e.definition = fresh }
      end
      entities.first.definition
    end

    def geometry_probes(collection)
      fail_command('geometry_too_large', 'Axis/scale normalization supports up to 5000 direct entities') if collection.length > 5000
      collection.map do |e|
        fail_command('entity_locked', 'A definition child is locked') if e.respond_to?(:locked?) && e.locked?
        points = case e.typename
                 when 'Group','ComponentInstance' then nil
                 when 'Face' then e.vertices.map(&:position)
                 when 'Edge' then [e.start.position,e.end.position]
                 when 'ConstructionPoint' then [e.position]
                 else fail_command('unsupported_entity', 'Axis/scale normalization supports faces, edges, points and instances')
                 end
        fail_command('geometry_too_large', 'A face exceeds 256 vertices') if points && points.length > 256
        [e, points, points ? nil : e.transformation]
      end
    end

    def rebase_definition(definition, frame)
      inverse = invertible(frame).inverse
      probes = geometry_probes(definition.entities)
      instances = definition.instances.select(&:valid?)
      fail_command('too_many_instances', 'Definition has more than 1000 direct instances') if instances.length > 1000
      before = instances.map(&:transformation)
      definition.entities.transform_entities(inverse, definition.entities.to_a) if definition.entities.length>0
      instances.zip(before).each { |e,t| e.transformation = t*frame }
      probes.each do |e,points,transform|
        if points
          actual = case e.typename
                   when 'Face' then e.vertices.map(&:position)
                   when 'Edge' then [e.start.position,e.end.position]
                   else [e.position]
                   end
          expected = points.map { |p| p.transform(inverse) }
          fail_command('postcondition_failed', 'Definition geometry did not retain its compensated coordinates') unless actual.length == expected.length && actual.zip(expected).all? { |p,q| p.distance(q).to_f < 1e-6 }
        else
          fail_command('postcondition_failed', 'Child transform mismatch') unless same_numbers(e.transformation.to_a, (inverse*transform).to_a)
        end
      end
      fail_command('postcondition_failed', 'A component placement changed during rebase') unless instances.zip(before).all? { |e,t| same_numbers((e.transformation*inverse).to_a,t.to_a) }
      definition.invalidate_bounds if definition.respond_to?(:invalidate_bounds)
      instances.length
    end

    def component_edit(args,dry)
      entities = targets(args['entity_ids']); editable(entities)
      entities.each do |e|
        fail_command('unsupported_entity','Live component definitions are not editable') if e.definition.respond_to?(:live_component?) && e.definition.live_component?
      end
      action = args['action']
      scope = args.fetch('scope','instance')
      fail_command('invalid_arguments', 'scope must be instance, selected or definition') unless %w[instance selected definition].include?(scope)
      o = args.fetch('options',{})
      fail_command('invalid_arguments', 'options must be an object') unless o.is_a?(Hash)
      allowed = case action
                when 'resize' then %w[size_mm anchor]
                when 'reset_scale' then %w[anchor]
                when 'set_axes' then %w[origin_mm xaxis yaxis]
                when 'partition','bake_scale' then []
                else fail_command('invalid_arguments', 'Unknown component edit action')
                end
      fail_command('invalid_arguments', 'Unexpected options for this action') unless (o.keys-allowed).empty?
      if %w[resize reset_scale].include?(action)
        fail_command('invalid_arguments', 'Transform-only actions use scope=instance and explicit entity_ids') unless scope=='instance'
        anchor = o.fetch('anchor',[0,0,0])
        anchor = numeric_triple({'anchor'=>anchor},'anchor',0,1)
        desired, expected = [], []
        sizes = numeric_triple(o,'size_mm',0.001,1_000_000) if action=='resize'
        entities.each do |e|
          box = e.definition.bounds
          fail_command('empty_definition', 'Cannot resize an empty definition') if box.empty?
          point = Geom::Point3d.new(box.min.to_a.zip(box.max.to_a,anchor).map { |a,b,f| a+(b-a)*f })
          lengths = component_axes(action=='resize' ? edit_transform*e.transformation : e.transformation)
          dims = box.max.to_a.zip(box.min.to_a).map { |a,b| a-b }
          fail_command('zero_dimension', 'Cannot resize a flat or zero-size axis') if action=='resize' && dims.any? { |n| n.abs < 1e-9 }
          factors = action=='resize' ? sizes.zip(dims,lengths).map { |s,d,l| s/(25.4*d*l) } : lengths.map { |l| 1.0/l }
          desired << invertible(e.transformation*Geom::Transformation.scaling(point,*factors))
          expected << [point,point.transform(edit_transform*e.transformation)]
        end
      elsif action=='partition' || scope=='selected'
        fail_command('invalid_arguments', 'Selected scope requires components sharing one definition') unless entities.all? { |e| e.typename=='ComponentInstance' } && entities.map(&:definition).uniq.length==1
      end
      if action=='set_axes'
        origin = numeric_triple(o,'origin_mm',-1e9,1e9).map { |n| n/25.4 }
        x,y = %w[xaxis yaxis].map { |key| unit(numeric_triple(o,key,-1e6,1e6)) }
        fail_command('invalid_arguments', 'New X and Y axes must be perpendicular') if dot(x,y).abs > 1e-9
        frame = Geom::Transformation.axes(Geom::Point3d.new(origin),Geom::Vector3d.new(x),Geom::Vector3d.new(y),Geom::Vector3d.new(cross(x,y)))
      elsif action=='bake_scale'
        factors = entities.map { |e| component_axes(e.transformation) }
        fail_command('incompatible_scales', 'Selected shared definition requires matching scale magnitudes') if scope=='selected' && factors.any? { |f| !same_numbers(f,factors.first) }
      end
      if %w[set_axes bake_scale].include?(action)
        definitions_editable!(entities.map(&:definition).uniq) if scope=='definition'
        entities.map(&:definition).uniq.each { |d| geometry_probes(d.entities) }
      end
      data = checked('dry_run'=>dry,'undoable'=>!dry,'action'=>action,'scope'=>scope,
        'before'=>entities.map { |e| instance_snapshot(e,edit_transform) },'paths_may_be_stale'=>%w[partition set_axes bake_scale].include?(action))
      return data if dry
      operation('Component '+action) do
        if %w[resize reset_scale].include?(action)
          entities.zip(desired).each { |e,t| e.transformation=t }
          entities.zip(desired,expected).each do |e,t,anchor_pair|
            fail_command('postcondition_failed', 'Dimensions or anchor changed unexpectedly') unless same_numbers(e.transformation.to_a,t.to_a) && anchor_pair[0].transform(edit_transform*e.transformation).distance(anchor_pair[1]).to_f<1e-6
          end
        elsif action=='partition'
          component_partition(entities)
        else
          if scope=='instance'
            entities.each { |e| e.make_unique if e.definition.instances.length>1 }
          elsif scope=='selected'
            component_partition(entities)
          end
          processed=[]; affected=0
          entities.each do |e|
            next if processed.include?(e.definition)
            q=action=='set_axes' ? frame : Geom::Transformation.scaling(Geom::Point3d.new(0,0,0),*component_axes(e.transformation).map { |n| 1.0/n })
            affected+=rebase_definition(e.definition,q)
            processed<<e.definition
          end
          data['affected_direct_instances']=affected
        end
        data.merge('after'=>entities.map { |e| instance_snapshot(e,edit_transform) })
      end
    end
  end
end
