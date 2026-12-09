# encoding: UTF-8
# Loaded only by a generated startup script with an exact disposable SKP path.
require 'json'
require 'fiber'
module ProbeNativeAcceptance
  extend self
  API=ProbePlannerNative
  def assert(value,message);raise message unless value;end
  def near(a,b,tolerance=0.001);assert((a-b).abs<=tolerance,"#{a} differs from #{b}");end
  def pause;Fiber.yield;end
  def guard
    assert(File.expand_path(@model.path).downcase==File.expand_path(EXPECTED_MODEL).downcase,'Refusing to edit a model outside the dedicated fixture')
  end
  def reset
    guard;@model.select_tool(nil);@model.active_path=nil;@model.selection.clear
    @model.start_operation('Acceptance fixture reset',true);@model.entities.clear!;@model.commit_operation;pause
  end
  def perform(method,args={})
    guard
    API::CommandExecutor.new(@model).call(method,{'expected_context'=>[]}.merge(args))
  end
  def shape(method,options,extra={});perform(method,{'name'=>'Native '+method,'options'=>options}.merge(extra));end
  def created(result);@model.find_entity_by_persistent_id(result.fetch('created')[0].fetch('persistent_id').to_i);end
  def check(name)
    reset
    before=API::GeometryPlanner.last_receipt
    begin
      yield
      @checks<<{'name'=>name,'passed'=>true,'calculation'=>(API::GeometryPlanner.last_receipt.equal?(before) ? nil : API::GeometryPlanner.last_receipt)}
    rescue Exception=>error
      @checks<<{'name'=>name,'passed'=>false,'error'=>error.message,'trace'=>error.backtrace.take(7)}
    end
    publish(false);pause
  end
  def publish(done)
    File.write(File.join(OUTPUT,'native-planner-results.json'),JSON.pretty_generate({'done'=>done,'passed'=>@checks.all? { |c| c['passed'] },'pid'=>Process.pid,'sketchup_version'=>Sketchup.version,'model_path'=>@model.path,'checks'=>@checks}),:encoding=>'UTF-8')
  end
  def box(entities)
    face=entities.add_face([[0,0,0],[10,0,0],[10,10,0],[0,10,0]]);face.reverse! if face.normal.z<0;face.pushpull(10)
  end
  def run
    @model=Sketchup.active_model;guard;@checks=[]
    check('profile projection / preview / source retained') do
      face=@model.entities.add_face([[0,0,0],[40,0,0],[40,0,10],[20,0,20],[0,0,10]])
      o={'outline_mm'=>[[0,0,0],[1000,0,0],[1000,800,0],[0,800,0]],'profile_path'=>[face.persistent_id.to_s]}
      count=@model.entities.length;preview=shape('project_surface',o,'dry_run'=>true)
      assert(@model.entities.length==count,'Preview edited the model');near(preview['planned']['bounds_mm']['max'][2],508)
      result=shape('project_surface',o);group=created(result)
      assert(group.valid? && face.valid?,'Source or output missing');assert(group.entities.grep(Sketchup::Face).length>0,'No faces')
      assert(result['calculation']['backend']=='pipe_probe','Unexpected calculator');assert(result['calculation']['worker_pid']!=Process.pid,'Calculation ran inside SketchUp')
    end
    check('existing faces / Z projection') do
      f=@model.entities.add_face([[0,0,10],[40,0,20],[40,40,20],[0,40,10]])
      result=shape('project_surface',{'mode'=>'surface','outline_mm'=>[[0,0,0],[1000,0,0],[1000,800,0],[0,800,0]],'surface_paths'=>[[f.persistent_id.to_s]]})
      assert(f.valid? && created(result).valid?,'Projection changed sources');near(result['planned']['bounds_mm']['min'][2],254)
    end
    check('planar spiral') do
      result=shape('create_spiral',{'radius_start_mm'=>100,'radius_end_mm'=>300,'turns'=>2,'segments_per_turn'=>16})
      assert(created(result).entities.grep(Sketchup::Edge).length==32,'Wrong planar spiral edge count');near(result['planned']['bounds_mm']['max'][2],0)
    end
    check('constant slope helix') do
      result=shape('create_spiral',{'radius_start_mm'=>100,'radius_end_mm'=>200,'slope_degrees'=>30,'segments_per_turn'=>32})
      assert(created(result).entities.grep(Sketchup::Edge).length==32,'Wrong helix count');assert(result['planned']['bounds_mm']['max'][2]>500,'Missing rise')
    end
    check('closed ramp / manifold') do
      group=created(shape('create_spiral',{'kind'=>'ribbon','pitch_mm'=>1000,'width_mm'=>200,'thickness_mm'=>20,'segments_per_turn'=>16}))
      assert(group.manifold?,'Ramp is not manifold')
    end
    check('chute cross section') do
      group=created(shape('create_spiral',{'kind'=>'ribbon','pitch_mm'=>1000,'segments_per_turn'=>16,'section_mm'=>[[-150,100],[-100,0],[100,0],[150,100]]}))
      assert(group.entities.grep(Sketchup::Face).length==96,'Wrong chute mesh')
    end
    check('horizontal stairs / closed parts') do
      group=created(shape('create_spiral',{'kind'=>'stairs','pitch_mm'=>1600,'steps'=>8,'tread_segments'=>2}))
      parts=group.entities.grep(Sketchup::Group);assert(parts.length==8 && parts.all?(&:manifold?),'Stair solids failed')
      parts.each { |part| near(part.bounds.depth.to_f*25.4,40) }
    end
    check('helical thread / manifold') do
      group=created(shape('create_spiral',{'kind'=>'thread','radius_start_mm'=>100,'pitch_mm'=>50,'turns'=>1,'thread_depth_mm'=>10,'segments_per_turn'=>16}))
      assert(group.manifold?,'Thread is not manifold')
    end
    check('Bezier straight controls / native Undo / Redo') do
      @model.start_operation('Control lines',true)
      edges=@model.entities.add_curve([[0,0,0],[4,8,4],[8,0,0]]);@model.commit_operation;pause
      original=@model.entities.length
      result=shape('create_bezier',{'control_paths'=>edges.map { |e| [e.persistent_id.to_s] },'segments'=>12})
      group=created(result);assert(group.entities.grep(Sketchup::Edge).length==12,'Bezier curve precision failed')
      pid=group.persistent_id
      Sketchup.undo;pause
      assert(@model.entities.length==original && edges.all?(&:valid?),'Undo did not restore control lines')
      Sketchup.send_action('editRedo:');pause
      assert(@model.entities.length==original+1,'Redo did not recreate exactly one group')
      assert(@model.find_entity_by_persistent_id(pid),'Redo persistent ID missing')
    end
    check('Bezier patch') do
      group=created(shape('create_bezier',{'kind'=>'surface','control_grid_mm'=>[[[0,0,0],[1000,0,100]],[[0,1000,100],[1000,1000,0]]],'segments_u'=>4,'segments_v'=>4}))
      assert(group.entities.grep(Sketchup::Face).length==32,'Wrong patch face count')
    end
    check('nested parent / source transform / target retained') do
      @model.start_operation('Nested fixture',true)
      parent=@model.entities.add_group;parent.name='Preserved parent'
      a=parent.entities.add_line([0,0,0],[1,2,0]);b=parent.entities.add_line([1,2,0],[2,0,0]);parent.transformation=Geom::Transformation.scaling(2,3,4)
      @model.commit_operation;pause
      result=shape('create_bezier',{'control_paths'=>[a,b].map { |e| [parent.persistent_id.to_s,e.persistent_id.to_s] },'segments'=>8},'target_path'=>[parent.persistent_id.to_s])
      assert(parent.valid? && a.valid? && b.valid? && parent.name=='Preserved parent','Parent/source changed')
      assert(parent.entities.grep(Sketchup::Group).length==1,'Output not nested');near(result['planned']['bounds_mm']['max'][0],101.6)
    end
    check('invalid projection / no partial geometry') do
      count=@model.entities.length
      begin
        shape('project_surface',{'outline_mm'=>[[0,0,0],[1000,0,0],[1000,800,0],[0,800,0]],'profile_mm'=>[[10,0,0],[1000,0,300]]})
        raise 'Invalid projection was accepted'
      rescue API::CommandError=>error
        assert(error.code=='projection_incomplete','Unexpected rejection: '+error.code)
      end
      assert(@model.entities.length==count,'Failed calculation modified model')
    end
    check('offset / arc / revolution native API') do
      square=[[0,0,0],[100,0,0],[100,100,0],[0,100,0]]
      result=perform('create_geometry','name'=>'Offset','kind'=>'offset','options'=>{'points_mm'=>square,'distance_mm'=>10})
      assert(created(result).entities.grep(Sketchup::Face).length==1,'Offset face missing')
      result=perform('create_geometry','name'=>'Arc','kind'=>'arc_three_point','options'=>{'points_mm'=>[[10,0,0],[0,10,0],[-10,0,0]],'segments'=>12})
      assert(created(result).entities.grep(Sketchup::Edge).first.curve.is_a?(Sketchup::ArcCurve),'Arc identity lost')
      result=perform('create_geometry','name'=>'Revolve','kind'=>'revolve','options'=>{'points_mm'=>[[100,0,0],[200,0,0],[200,0,100],[100,0,100]],'pivot_mm'=>[0,0,0],'axis'=>[0,0,1],'sweep_degrees'=>360,'segments'=>12})
      assert(created(result).manifold?,'Revolution opened')
    end
    check('sliding window dimensions / solids') do
      materials={};%w[frame glass seal hardware].each { |name| material=@model.materials['accept-'+name] || @model.materials.add('accept-'+name);materials[name]=material.name }
      result=perform('create_sliding_window','name'=>'Window','origin_mm'=>[0,0,0],'width_mm'=>1200,'height_mm'=>900,'depth_mm'=>100,'materials'=>materials)
      group=created(result);assert(group.entities.grep(Sketchup::Group).all?(&:manifold?),'Window sections opened')
      near(group.bounds.width.to_f*25.4,1200);near(group.bounds.height.to_f*25.4,100);near(group.bounds.depth.to_f*25.4,900)
    end
    check('component resize / isolation') do
      @model.start_operation('Shared definition fixture',true)
      definition=@model.definitions.add('Acceptance component');box(definition.entities)
      first=@model.entities.add_instance(definition,Geom::Transformation.new);other=@model.entities.add_instance(definition,Geom::Transformation.translation([30,0,0]));@model.commit_operation;pause
      perform('component_edit','action'=>'resize','entity_ids'=>[first.persistent_id.to_s],'scope'=>'instance','options'=>{'size_mm'=>[508,254,254]})
      near(first.bounds.width.to_f*25.4,508);near(other.bounds.width.to_f*25.4,254)
    end
    check('DC attribute authoring / native engine') do
      @model.start_operation('DC fixture',true);definition=@model.definitions.add('Acceptance dynamic');box(definition.entities);instance=@model.entities.add_instance(definition,Geom::Transformation.new);@model.commit_operation;pause
      result=perform('dynamic_component','instance_path'=>[instance.persistent_id.to_s],'action'=>'create','storage'=>'definition','redraw'=>false,'updates'=>[{'name'=>'LenX','value'=>254,'kind'=>'length','access'=>'TEXTBOX','label'=>'Width'}])
      near(definition.get_attribute('dynamic_attributes','lenx'),10)
      status=API::DynamicComponentReader.new(@model).call('instance_path'=>[instance.persistent_id.to_s])
      assert(status.is_a?(Hash),'DC query failed')
      engine=API::CommandExecutor.new(@model).send(:dynamic_engine)
      assert(engine,'Dynamic Components native engine is unavailable')
      redraw=perform('dynamic_component','instance_path'=>[instance.persistent_id.to_s],'action'=>'redraw','redraw'=>true)
      assert(redraw['redraw_invoked'],'DC redraw was not invoked');assert(instance.valid?,'DC root disappeared')
    end
    reset
    result=shape('create_spiral',{'kind'=>'stairs','radius_start_mm'=>1000,'pitch_mm'=>3000,'steps'=>16,'width_mm'=>600,'tread_segments'=>3})
    @model.active_view.camera=Sketchup::Camera.new([150, -180, 140],[0,0,60],[0,0,1]);@model.active_view.zoom_extents
    @model.save(EXPECTED_MODEL);publish(true)
    @undo_observer=UndoObserver.new;@model.add_observer(@undo_observer)
    File.write(File.join(OUTPUT,'ready.json'),JSON.generate({'pid'=>Process.pid,'group_id'=>created(result).persistent_id.to_s,'entities'=>@model.entities.length}),:encoding=>'UTF-8')
  end
  class UndoObserver < Sketchup::ModelObserver
    def onTransactionUndo(model);report('undo',model);end
    def onTransactionRedo(model);report('redo',model);end
    def report(event,model)
      return unless File.expand_path(model.path).downcase==File.expand_path(EXPECTED_MODEL).downcase
      UI.start_timer(0.05,false) { File.write(File.join(OUTPUT,'gui-'+event+'.json'),JSON.generate({'event'=>event,'root_count'=>model.entities.length,'pid'=>Process.pid}),:encoding=>'UTF-8') }
    end
  end
  def start
    @fiber=Fiber.new do
      begin run
      rescue Exception=>e
        File.write(File.join(OUTPUT,'fatal.json'),JSON.pretty_generate({'message'=>e.message,'trace'=>e.backtrace}),:encoding=>'UTF-8')
      end
    end
    @timer=UI.start_timer(0.1,true) { if @fiber.alive?;@fiber.resume;else UI.stop_timer(@timer);end }
  end
end
ProbeNativeAcceptance.start
