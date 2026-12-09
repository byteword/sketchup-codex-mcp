# encoding: UTF-8
module SUPipeProbe
  class FeatureBrowser
    CATEGORIES=[["system","연결·작업"],["inspect","조회·선택"],["draw","그리기·곡면"],["edit","편집·변환"],["components","컴포넌트·동적 규칙"],["materials","재질·속성"],["view","장면·보기"],["documents","주석·파일"],["library","기법 라이브러리"],["addons","지도·애드온"],["diagnostics","시험·진단"]].freeze
    def initialize(&changed);@changed=changed;end
    def visible?;!!(@dialog && @dialog.visible?);end
    def close;@dialog.close if @dialog;end
    def show(category='')
      @category=CATEGORIES.any? { |id,_| id==category } ? category : ''
      if @dialog;@dialog.show;filter;return;end
      @dialog=UI::HtmlDialog.new(:dialog_title=>'SketchUp MCP API 안내',:preferences_key=>'SUPipeProbe.Features',:width=>1020,:height=>740,:resizable=>true,:style=>UI::HtmlDialog::STYLE_DIALOG)
      @dialog.set_file(File.join(__dir__,'feature_browser.html'))
      @dialog.add_action_callback('catalogReady') { |_context| filter }
      @dialog.set_on_closed { @dialog=nil;@changed.call if @changed }
      @dialog.show;@changed.call if @changed
    end
    def filter
      @dialog.execute_script('window.selectCategory('+JSON.generate(@category)+');') if @dialog && @dialog.visible?
    end
  end
end
