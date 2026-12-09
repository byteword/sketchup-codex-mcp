# encoding: UTF-8
require_relative 'extended_double'
module Geom
  class Transformation
    def self.axes(origin,x,y,z)
      o=origin.to_a;x=x.to_a;y=y.to_a;z=z.to_a
      new(Matrix[[x[0],y[0],z[0],o[0]],[x[1],y[1],z[1],o[1]],[x[2],y[2],z[2],o[2]],[0,0,0,1]])
    end
  end
end
module SketchupDouble
  module Attributes
    def attribute_dictionary(name,create=false)
      @attributes||={}
      @attributes[name]||={} if create
      @attributes[name]
    end
    def set_attribute(name,key,value); attribute_dictionary(name,true)[key]=value; end
    def get_attribute(name,key,default=nil); (attribute_dictionary(name,false)||{}).fetch(key,default); end
    def delete_attribute(name,key); (attribute_dictionary(name,false)||{}).delete(key); end
  end
  class Entity
    include Attributes
  end
  class Definition
    include Attributes
    alias_method :copy_before_dynamic,:deep_copy
    def deep_copy(model)
      copy=copy_before_dynamic(model)
      copy.instance_variable_set(:@attributes,Marshal.load(Marshal.dump(@attributes||{})))
      copy
    end
    def invalidate_bounds
      @bounds=Geom::BoundingBox.new
      @entities.each do |e|
        if e.respond_to?(:points); e.points.each { |p| @bounds.add(Geom::Point3d.new(p)) }
        elsif e.respond_to?(:transformation) && !e.definition.bounds.empty?
          8.times { |i| @bounds.add(e.definition.bounds.corner(i).transform(e.transformation)) }
        end
      end
      true
    end
  end
  class Collection
    def transform_entities(transform,entities)
      entities.each do |e|
        if e.respond_to?(:transformation=);e.transformation=transform*e.transformation
        elsif e.respond_to?(:points);e.points.each { |p| p.replace(Geom::Point3d.new(p).transform(transform).to_a) }
        end
      end
      @parent.invalidate_bounds if @parent.respond_to?(:invalidate_bounds)
      true
    end
  end
  class Model
    alias_method :start_before_component,:start_operation
    def start_operation(label,disable)
      result=start_before_component(label,disable)
      @operation[:component_attributes]=@all.map(&:definition).uniq.map { |d| [d,Marshal.load(Marshal.dump(d.instance_variable_get(:@attributes)||{}))] }
      @operation[:component_points]=@all.map(&:definition).uniq.flat_map { |d| d.entities.select { |e| e.respond_to?(:points) }.map { |e| [e,Marshal.load(Marshal.dump(e.points))] } }
      result
    end
    alias_method :restore_before_component,:restore
    def restore(snapshot)
      restore_before_component(snapshot)
      (snapshot[:component_attributes]||[]).each { |d,a| d.instance_variable_set(:@attributes,a) }
      (snapshot[:component_points]||[]).each { |e,p| e.points.replace(p) }
    end
  end
end
