# encoding: UTF-8
module SUPipeProbe
  # Resolve a parent occurrence without opening or exploding its instances.
  module TargetContext
    METHODS = %w[project_surface create_spiral create_bezier update_entity_properties move_entities rotate_entities scale_entities
      duplicate_entities erase_entities make_unique group_entities create_box component component_edit edit_geometry mirror_entities entity_attributes component_behavior].freeze

    private

    def clear_target_context
      @target_path = @target_entities = @target_transform = nil
      @edit_scope = nil
    end

    def prepare_target_context(method, args)
      @edit_scope=args.fetch('edit_scope','unique')
      fail_command('invalid_arguments','edit_scope must be unique or definition with an explicit target_path') unless %w[unique definition].include?(@edit_scope) && (!args.key?('edit_scope') || args.key?('target_path'))
      return unless args.key?('target_path')
      fail_command('invalid_arguments', 'target_path is not supported by this command') unless TargetContext::METHODS.include?(method)
      values = ids(args['target_path'], 32, true)
      # Native entity coordinates can change while an edit context is open.
      # Resolve absolute paths only from the model root on all supported versions.
      fail_command('context_mismatch', 'Close the current edit context before using target_path; expected_context must be []') unless (@model.active_path || []).empty?
      collection, path, definitions = @model.entities, [], []
      transform = Geom::Transformation.new
      values.each do |id|
        entity = @model.find_entity_by_persistent_id(id.to_i)
        unless entity && entity.valid? && %w[Group ComponentInstance].include?(entity.typename) && entity.parent == collection.parent
          fail_command('target_path_mismatch', 'Target parent path is stale or belongs to another parent; refresh discovery')
        end
        fail_command('locked_context', 'A target ancestor is locked') if entity.locked?
        definition = entity.definition
        fail_command('target_path_mismatch', 'Cyclic target parent path') if definitions.include?(definition)
        fail_command('shared_edit_context', 'Make shared target ancestors unique from outermost to innermost, refreshing child paths after each command') if definition.instances.length > 1 && @edit_scope != 'definition'
        fail_command('unsupported_entity', 'Live component contents cannot be edited') if definition.respond_to?(:live_component?) && definition.live_component?
        transform = invertible(transform * entity.transformation)
        path << entity
        definitions << definition
        collection = definition.entities
      end
      definitions_editable!(definitions) if @edit_scope=='definition'
      @target_path, @target_entities, @target_transform = path, collection, transform
    end

    def edit_path
      @target_path || @model.active_path || []
    end

    def edit_entities
      @target_entities || @model.active_entities
    end

    def edit_transform
      @target_transform || @model.edit_transform
    end
  end
end
