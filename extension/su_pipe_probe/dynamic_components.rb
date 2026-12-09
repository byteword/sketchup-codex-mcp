# encoding: UTF-8
require 'json'
require_relative 'component_support'
module SUPipeProbe
  module DynamicAttributes
    DICTIONARY = 'dynamic_attributes'.freeze
    def dynamic_attributes(entity)
      dictionary=entity.attribute_dictionary(DICTIONARY,false)
      result={}
      if dictionary
        dictionary.each_pair do |key,value|
          raise ArgumentError,'Dynamic attributes exceed 256 keys per entity' if result.length>=256
          raise ArgumentError,'Dynamic attribute value is too large' if JSON.generate(value).bytesize>8192
          result[key.to_s]=value
        end
      end
      result
    end
    def dynamic_engine
      return nil unless defined?($dc_observers) && $dc_observers && $dc_observers.respond_to?(:get_latest_class)
      engine=$dc_observers.get_latest_class
      engine && engine.respond_to?(:redraw) ? engine : nil
    end
    def dynamic_engine_status
      engine=dynamic_engine
      {'available'=>!!engine,'extension_version'=>(defined?($dc_extension) && $dc_extension ? $dc_extension.version.to_s : nil),
       'redraw_arity'=>engine ? engine.method(:redraw).arity : nil,
       'integration'=>'Dynamic Components extension internal redraw; not the Live Components API'}
    end
  end

  class DynamicComponentReader
    include ComponentSupport
    include DynamicAttributes
    def initialize(model); @model=model; end
    def call(args)
      path=resolve_component_path(args['instance_path']); root=path.last
      depth=args.fetch('max_depth',4);limit=args.fetch('limit',50)
      raise ArgumentError,'Invalid depth/limit' unless depth.is_a?(Integer) && depth.between?(0,8) && limit.is_a?(Integer) && limit.between?(1,100)
      items=[];truncated=false;scanned=0
      walk=lambda do |entity,ids,level,seen|
        if items.length>=limit;truncated=true;return;end
        instance=dynamic_attributes(entity);definition=dynamic_attributes(entity.definition)
        effective=definition.merge(instance)
        items<<{'instance_path'=>ids,'type'=>entity.typename,'name'=>entity.name.to_s[0,256],
          'definition_name'=>entity.definition.name.to_s[0,256],'shared_direct_instances'=>entity.definition.instances.length,
          'instance_attributes'=>instance,'definition_attributes'=>definition,'effective_attributes'=>effective,
          'dynamic'=>!effective.empty?}
        raise ArgumentError,'Dynamic response exceeds 40000 bytes; reduce depth/limit' if JSON.generate(items).bytesize>40_000
        entity.definition.entities.each do |child|
          scanned+=1;raise ArgumentError,'Dynamic traversal exceeds 20000 entities' if scanned>20_000
          next unless child.valid? && %w[Group ComponentInstance].include?(child.typename)
          if level>=depth;truncated=true;next;end
          raise ArgumentError,'Cyclic dynamic hierarchy' if seen.include?(child.definition)
          walk.call(child,ids+[child.persistent_id.to_s],level+1,seen+[child.definition])
        end
      end
      walk.call(root,args['instance_path'],0,[root.definition])
      {'engine'=>dynamic_engine_status,'items'=>items,'complete'=>!truncated,'truncated'=>truncated,
       'notes'=>['Values/formulas retain native DC storage units; length values are normally inches. Instance values override definition defaults. Query again after redraw because child IDs may change.']}
    end
  end

  module DynamicComponents
    include DynamicAttributes
    private
    # DC's shipped dialogs use JavaScript escape/unescape, including UTF-16
    # %uXXXX sequences. URI percent-encoding corrupts non-ASCII option labels.
    def dynamic_option_escape(value)
      value.to_s.encode('UTF-16BE').unpack('n*').map do |n|
        if n<128 && n.chr.match(/[A-Za-z0-9@*_+\-.\/]/); n.chr
        else n<256 ? format('%%%02X',n) : format('%%u%04X',n)
        end
      end.join
    end

    def dynamic_value(value,kind,factor)
      dynamic_scalar(value)
      valid=case kind
            when 'length','number' then value.is_a?(Numeric)
            when 'string' then value.is_a?(String)
            when 'boolean' then value==true || value==false
            end
      fail_command('invalid_arguments','Value does not match its declared kind') unless valid
      return value*factor if kind=='length'
      return value ? 1 : 0 if kind=='boolean'
      value
    end

    def dynamic_scalar(value)
      valid=value.is_a?(String) && value.length<=2048 && !value.include?("\0") ||
        value.is_a?(Numeric) && value.to_f.finite? && value.abs<=1e9 || value==true || value==false
      fail_command('invalid_arguments','Dynamic values must be bounded strings, numbers or booleans') unless valid
      value
    end

    def dynamic_component(args,dry)
      fail_command('context_mismatch','Dynamic editing requires model root') unless (@model.active_path || []).empty?
      root_path=resolve_component_path(args['instance_path']);root=root_path.last
      fail_command('unsupported_entity','Dynamic root must be a component instance') unless root.typename=='ComponentInstance'
      action=args['action'];storage=args.fetch('storage','instance');all=args.fetch('affect_all_instances',false)
      fail_command('invalid_arguments','Invalid dynamic action/storage') unless %w[create set_values set_formulas configure redraw].include?(action) && %w[instance definition].include?(storage)
      fail_command('invalid_arguments','affect_all_instances must be boolean') unless all==true || all==false
      redraw=args.fetch('redraw',true)
      fail_command('invalid_arguments','redraw must be boolean') unless redraw==true || redraw==false
      fail_command('invalid_arguments','redraw action requires redraw=true') if action=='redraw' && !redraw
      updates=args.fetch('updates',[])
      fail_command('invalid_arguments','Provide 1..64 updates, or none for redraw') unless updates.is_a?(Array) && (action=='redraw' ? updates.empty? : updates.length.between?(1,64))
      fail_command('invalid_arguments','Creating/configuring a DC requires definition storage') if %w[create configure].include?(action) && storage!='definition'
      unit=args.fetch('length_unit','mm');units={'mm'=>1.0/25.4,'cm'=>1.0/2.54,'m'=>1000.0/25.4,'in'=>1.0}
      fail_command('invalid_arguments','Invalid length unit') unless units.key?(unit)
      paths=[root_path];planned=[];seen={}
      updates.each do |update|
        fields=%w[path name value kind formula formula_units access label options]
        fail_command('invalid_arguments','Invalid dynamic update fields') unless update.is_a?(Hash) && (update.keys-fields).empty?
        relative=update.fetch('path',[]);ids(relative,16,true)
        path=resolve_component_path(args['instance_path']+relative);entity=path.last;paths<<path
        name=update['name']
        fail_command('invalid_arguments','Attribute names start with a letter, followed by letters, digits or underscores; max 64') unless name.is_a?(String) && name.match(/\A[a-zA-Z][a-zA-Z0-9_]{0,63}\z/)
        name=name.downcase
        owner=storage=='definition' && entity.typename=='ComponentInstance' ? entity.definition : entity
        signature=[owner.object_id,name]
        fail_command('invalid_arguments','Duplicate update for the same stored attribute') if seen[signature]
        seen[signature]=true
        values={}; deletes=[]
        inferred=update['value'].is_a?(String) ? 'string' : [true,false].include?(update['value']) ? 'boolean' : 'number'
        kind=update.fetch('kind',%w[lenx leny lenz x y z].include?(name) ? 'length' : inferred)
        fail_command('invalid_arguments','kind must be length, number, string or boolean') unless %w[length number string boolean].include?(kind)
        fail_command('invalid_arguments','set_values needs value only, without formula/metadata') if action=='set_values' && (!update.key?('value') || (update.keys-%w[path name value kind]).any?)
        fail_command('invalid_arguments','set_formulas needs formula and optional formula_units only') if action=='set_formulas' && (!update.key?('formula') || (update.keys-%w[path name formula formula_units]).any?)
        if update.key?('value')
          value=dynamic_value(update['value'],kind,units[unit])
          fail_command('invalid_arguments','copies must be an integer from 0 to 1000') if name=='copies' && !(value.is_a?(Numeric) && value==value.to_i && value.between?(0,1000))
          # A literal update must not silently destroy an authored formula.
          formula=dynamic_attributes(entity.definition).merge(dynamic_attributes(entity)).fetch('_'+name+'_formula',nil)
          fail_command('formula_driven_attribute','Clear or edit the formula explicitly before assigning a literal value') if action=='set_values' && formula && !formula.to_s.empty?
          values[name]=value
        end
        if update.key?('formula')
          formula=update['formula']
          if formula.nil?;deletes<<'_'+name+'_formula'
          else
            fail_command('invalid_arguments','Formula must be 1..2048 characters without NUL') unless formula.is_a?(String) && formula.length.between?(1,2048) && !formula.include?("\0")
            values['_'+name+'_formula']=formula.sub(/\A=/,'')
            fail_command('invalid_arguments','Formula cannot be empty') if values['_'+name+'_formula'].strip.empty?
          end
        end
        if update.key?('formula_units')
          fail_command('invalid_arguments','Formula units must be INCHES, CENTIMETERS, FLOAT or STRING') unless %w[INCHES CENTIMETERS FLOAT STRING].include?(update['formula_units'])
          values['_'+name+'_formulaunits']=update['formula_units']
        end
        if %w[create configure].include?(action)
          values['_'+name+'_units']={'length'=>'MILLIMETERS','number'=>'FLOAT','string'=>'STRING','boolean'=>'BOOLEAN'}[kind]
          values['_'+name+'_label']=name
          if update.key?('label');values['_'+name+'_formlabel']=label(update['label']);end
          if update.key?('access')
            fail_command('invalid_arguments','access must be NONE, VIEW, TEXTBOX or LIST') unless %w[NONE VIEW TEXTBOX LIST].include?(update['access'])
            values['_'+name+'_access']=update['access']
          end
          if update.key?('options')
            choices=update['options']
            fail_command('invalid_arguments','Provide 1..64 list choices') unless choices.is_a?(Array) && choices.length.between?(1,64)
            pairs=choices.map do |choice|
              fail_command('invalid_arguments','List choices need label and value') unless choice.is_a?(Hash) && choice.keys.sort==%w[label value]
              value=dynamic_value(choice['value'],kind,units[unit])
              [label(choice['label']),value.to_s]
            end
            values['_'+name+'_options']=pairs.map { |k,v| '&'+dynamic_option_escape(k)+'='+dynamic_option_escape(v) }.join+'&'
            values['_'+name+'_access']='LIST'
          end
        end
        fail_command('invalid_arguments','Update contains no value, formula or configuration') if values.empty? && deletes.empty?
        planned<<[owner,values,deletes,path.map { |e| e.persistent_id.to_s }]
      end
      affected=paths.flatten.uniq
      fail_command('locked_context','A dynamic target/ancestor is locked') if affected.any?(&:locked?)
      shared=paths.any? { |p| p[0...-1].any? { |e| e.definition.instances.length>1 } } || storage=='definition' && affected.any? { |e| e.definition.instances.length>1 }
      fail_command('shared_definition','Explicit affect_all_instances=true is required for shared dynamic edits; make_unique first for a single copy') if shared && !all
      occurrences=definitions_editable!(affected.map(&:definition).uniq)
      roots=[root]
      if redraw && all
        # A nested definition may also occur beneath a different assembly.
        # Recalculate those containing components as well, once per entity.
        changed_definitions=planned.select { |owner,_,_,_| owner.typename=='ComponentDefinition' }.map(&:first)
        roots+=root.definition.instances.select(&:valid?)
        occurrences.each do |entity,path,_|
          next unless changed_definitions.include?(entity.definition)
          containing=path.find { |item| item.typename=='ComponentInstance' }
          roots<<containing if containing
        end
      end
      roots.uniq!
      fail_command('too_many_instances','Redraw supports at most 25 containing components') if redraw && roots.length>25
      if redraw
        pending=roots.dup;visited=[];scanned=0
        until pending.empty?
          entity=pending.shift
          fail_command('locked_context','Redraw would enter a locked child') if entity.locked?
          next if visited.include?(entity.definition)
          visited<<entity.definition
          entity.definition.entities.each do |child|
            scanned+=1
            fail_command('geometry_too_large','Redraw preflight exceeds 20000 entities') if scanned>20_000
            pending<<child if child.valid? && %w[Group ComponentInstance].include?(child.typename)
          end
        end
        definitions_editable!(visited)
      end
      engine=dynamic_engine
      fail_command('dynamic_engine_unavailable','Enable a compatible Dynamic Components extension exposing redraw') if redraw && !engine
      if engine && redraw
        arity=engine.method(:redraw).arity
        fail_command('dynamic_engine_incompatible','Dynamic redraw signature is unsupported') unless [1,2,-2,-3].include?(arity)
      end
      data=checked('dry_run'=>dry,'undoable'=>!dry,'action'=>action,'storage'=>storage,'engine'=>dynamic_engine_status,
        'planned'=>planned.map { |_,v,d,p| {'instance_path'=>p,'set'=>v,'delete'=>d} },'redraw_requested'=>redraw,'redraw_root_count'=>redraw ? roots.length : 0,'paths_may_be_stale'=>redraw)
      return data if dry
      operation('Dynamic component '+action) do
        planned.each do |owner,values,deletes,_|
          deletes.each { |key| owner.delete_attribute(DynamicAttributes::DICTIONARY,key) }
          values.each { |key,value| owner.set_attribute(DynamicAttributes::DICTIONARY,key,value) }
          fail_command('postcondition_failed','Dynamic attribute write failed') unless values.all? { |key,value| owner.get_attribute(DynamicAttributes::DICTIONARY,key)==value } && deletes.all? { |key| owner.get_attribute(DynamicAttributes::DICTIONARY,key).nil? }
        end
        if action=='create'
          root.definition.set_attribute(DynamicAttributes::DICTIONARY,'_hasbehaviors',1.0)
          root.definition.set_attribute(DynamicAttributes::DICTIONARY,'_formatversion',1.0)
        end
        if redraw
          roots.each { |instance| engine.method(:redraw).arity==1 ? engine.redraw(instance) : engine.redraw(instance,false) }
          fail_command('postcondition_failed','Dynamic redraw removed the requested root') unless root.valid?
        end
        data.merge('after'=>{'instance_attributes'=>dynamic_attributes(root),'definition_attributes'=>dynamic_attributes(root.definition)},
          'redraw_invoked'=>redraw,'verification'=>redraw ? 'Engine returned; inspect evaluated attributes and geometry for authored formula errors' : 'Stored attributes verified; geometry not recalculated')
      end
    end
  end
end
