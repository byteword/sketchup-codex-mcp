# encoding: UTF-8
module SUPipeProbe
  module ComponentSupport
    # Full occurrence traversal is necessary: definition.instances alone does not
    # reveal a locked grandparent or a shared ancestor's other occurrences.
    def component_occurrences(definitions)
      found, count = [], 0
      walk = lambda do |collection, path, locked, seen|
        raise ArgumentError, 'Component hierarchy exceeds 32 levels' if path.length > 32
        collection.each do |e|
          count += 1
          raise ArgumentError, 'Component traversal exceeds 20000 entities' if count > 20_000
          next unless e.valid? && %w[Group ComponentInstance].include?(e.typename)
          d = e.definition
          raise ArgumentError, 'Cyclic component hierarchy' if seen.include?(d)
          current = path + [e]
          blocked = locked || e.locked?
          found << [e, current, blocked] if definitions.include?(d)
          walk.call(d.entities, current, blocked, seen + [d])
        end
      end
      walk.call(@model.entities, [], false, [])
      found
    end

    def definitions_editable!(definitions)
      definitions.each do |d|
        fail_command('unsupported_entity', 'Live/procedural component definitions are not editable') if d.respond_to?(:live_component?) && d.live_component?
        fail_command('locked_context', 'A definition instance is locked') if d.instances.any? { |e| e.valid? && e.locked? }
      end
      occurrences = component_occurrences(definitions)
      fail_command('locked_context', 'An affected component occurrence or ancestor is locked') if occurrences.any? { |entry| entry[2] }
      occurrences
    end

    def resolve_component_path(values)
      unless values.is_a?(Array) && values.length.between?(1,32) && values.all? { |s| s.is_a?(String) && s.match(/\A[1-9][0-9]{0,18}\z/) }
        raise ArgumentError, 'Provide a full instance path of 1..32 persistent ID strings'
      end
      collection, path, seen = @model.entities, [], []
      values.each do |id|
        e = @model.find_entity_by_persistent_id(id.to_i)
        raise ArgumentError, 'Stale or invalid component path' unless e && e.valid? && %w[Group ComponentInstance].include?(e.typename) && e.parent == collection.parent
        raise ArgumentError, 'Cyclic component path' if seen.include?(e.definition)
        path << e
        seen << e.definition
        collection = e.definition.entities
      end
      path
    end

    def component_axes(transform)
      a = invertible(transform).to_a
      axes = [a[0,3],a[4,3],a[8,3]]
      lengths = axes.map { |v| Math.sqrt(v.inject(0.0) { |sum,n| sum+n*n }) }
      axes.combination(2).each do |u,v|
        product = Math.sqrt(u.inject(0.0) { |s,n| s+n*n } * v.inject(0.0) { |s,n| s+n*n })
        fail_command('unsupported_transform', 'Dimension and scale edits require orthogonal axes, without shear') if u.zip(v).inject(0.0) { |s,(x,y)| s+x*y }.abs > product*1e-9
      end
      lengths
    end
  end
end
