require "./spec_helper"
require "../../src/commands/docs"

# Distinct values make a swapped binding visible even when two defaults agree.
private THEME = <<-CSS
  :root {
    --sidebar-bg: #100001; --sidebar-text: #100002; --sidebar-link-hover: #100003;
    --sidebar-shadow: #100004; --sidebar-input-shadow: #100005; --sidebar-input-focus-shadow: #100006;
    --sidebar-focus-outline: #100007; --sidebar-width: 28em; --project-name-color: #100009;
    --body-bg: #100010; --body-text: #100011; --body-font: Georgia;
    --link-color: #100013; --link-visited: #100014; --heading-color: #100015;
    --type-name-color: #100016; --type-name-bg: #100017; --type-name-border: #100018;
    --code-font: Consolas; --code-bg: #100020; --pre-bg: #100021; --pre-border: #100022; --pre-text: #100023;
    --signature-bg: #100024; --signature-color: #100025; --signature-border: #100026;
    --signature-hover-bg: #100027; --signature-hover-border: #100028;
    --accent-primary: #100029; --accent-secondary: #100030; --accent-highlight: #100031;
    --kind-color: #100032; --inherited-link: #100033; --inherited-link-hover: #100034; --inherited-tooltip-bg: #100035;
    --syntax-comment: #100036; --syntax-number: #0c6b74; --syntax-type: #06616a;
    --syntax-string: #100039; --syntax-interpolation: #100040; --syntax-keyword: #100041;
    --syntax-operator: #100042; --syntax-method: #100043; --h2-border: #100044; --table-border: #100045;
    --search-current-border: #100046; --search-current-bg: #100047; --search-args-color: #100048;
    --permalink-color: #100049; --ai-btn-bg: #100050; --ai-btn-border: #100051;
    --ai-btn-text: #100052; --ai-btn-hover-bg: #100053;
  }
  CSS

private THEME_VALUES = THEME.scan(/(--[\w-]+): ([^;]+);/).to_h { |match| {match[1], match[2]} }

private def apply_theme(css : String) : String
  css.gsub(/var\((--[\w-]+)(?:,[^)]+)?\)/) { THEME_VALUES[$1] }
end

# The value of a theme variable in light and in dark mode.
private def values(variable : String) : {String?, String?}
  light, dark = Shards::Commands::Docs::CSS_VARIABLES.split("@media").map(&.match(/#{variable}: ([^;]+);/).try(&.[1]))
  {light, dark || light}
end

module Shards::Commands
  describe Docs do
    describe ".use_theme_variables" do
      context "at the boundary of one declaration" do
        it "binds a single link color" do
          Docs.use_theme_variables("a{color:red}").should eq("a{color:var(--link-color)}")
        end
      end

      context "just past the boundary of one declaration" do
        it "keeps empty input and an empty rule unchanged" do
          Docs.use_theme_variables("").should eq("")
          rule = Docs.use_theme_variables("a{}")
          rule.should eq("a{}")
          rule.should_not contain("var(")
        end
      end

      it "binds every selector and property to its own theme value" do
        THEME_VALUES.values.uniq!.size.should eq(53)
        expected = <<-CSS
          html, body { background: #100010; }
          body { font-family: Georgia; color: #100011; }
          a { color: #100013; }
          a:visited { color: #100014; }
          .main-content a:visited { color: #100014; }
          h1, h2, h3, h4, h5, h6 { color: #100015; }
          h2 { border-bottom: 1px solid #100044; }
          h1.type-name { color: #100016; background-color: #100017; border: 1px solid #100018; }
          .sidebar { width: 28em; color: #100002; background-color: #100001; box-shadow: inset -3px 0 4px #100004; }
          .sidebar input { box-shadow: 0px 3px 5px #100005; }
          .sidebar input:focus { box-shadow: 0px 5px 6px #100006; }
          .sidebar a:focus { outline: 1px solid #100007; }
          .sidebar .current > a, .sidebar a:hover { color: #100003; }
          .project-name { color: #100009; }
          .kind { color: #100032; }
          .entry-const { font-family: Consolas; }
          .superclass-hierarchy .superclass a, .other-type a, .entry-summary .signature { font-family: Consolas; background-color: #100024; color: #100025; border: 1px solid #100026; }
          .superclass-hierarchy .superclass a, .superclass-hierarchy .superclass a:visited, .other-type a, .other-type a:visited, .entry-summary .signature, .entry-summary a:visited { font-family: Consolas; background-color: #100024; color: #100025; border: 1px solid #100026; }
          .entry-detail .signature { font-family: Consolas; background-color: #100024; color: #100025; border: 1px solid #100026; }
          .superclass-hierarchy .superclass a:hover, .other-type a:hover, .entry-summary .signature:hover { background: #100027; border-color: #100028; }
          .entry-detail:target .signature { background-color: #100031; border: 1px solid #100028; }
          .entry-detail .signature .method-permalink { color: #100049; }
          .methods-inherited a { color: #100033; }
          .methods-inherited a, .methods-inherited a:visited { color: #100033; }
          .methods-inherited a:hover { color: #100034; }
          .methods-inherited .tooltip>span { background: #100035; }
          .methods-inherited .tooltip * { color: #100029; }
          pre { color: #100023; background: #100021; border: 1px solid #100022; }
          table { background: #100021; border: 1px solid #100045; }
          pre, table { color: #100023; background: #100021; }
          table th { border-bottom: 1px solid #100045; }
          code { font-family: Consolas; }
          :not(pre) > code { background-color: #100020; }
          :not(pre)>code { background-color: #100020; }
          .c { color: #100036; }
          .n { color: #0c6b74; }
          .t { color: #06616a; }
          .s { color: #100039; }
          .i { color: #100040; }
          .k { color: #100041; }
          .o { color: #100042; }
          .m { color: #100043; }
          .search-result.current { border-left-color: #100046; background-color: #100047; }
          .search-result.current:hover, .search-result.current:focus { border-left-color: #100003; }
          .search-result:not(.current):hover .search-result__title > a, .search-result:not(.current):focus .search-result__title > a, .search-result__title > a:focus { color: #100003; }
          .search-result__title > a > .args { color: #100048; }
          CSS
        # Supply only the selectors and properties to the transform.
        input = expected.gsub(/: [^;{}]+;/, ": initial;")
        apply_theme(Docs.use_theme_variables(input)).should eq(expected)

        buttons = apply_theme(Docs::AI_BUTTONS_CSS).gsub(/\s+/, " ")
        buttons.should contain(".ai-assistant-bar { display: flex; gap: 8px; align-items: center; margin: 15px 0; padding: 10px 0; border-top: 1px solid #100044; flex-wrap: wrap; }")
        buttons.should contain(".ai-assistant-bar .ai-label { font-size: 13px; color: #100052; margin-right: 4px; }")
        buttons.should contain(".ai-btn { display: inline-flex; align-items: center; gap: 6px; padding: 5px 12px; border: 1px solid #100051; border-radius: 6px; background: #100050; color: #100052; text-decoration: none; font-size: 13px; cursor: pointer; transition: background .15s, border-color .15s; }")
        buttons.should contain(".ai-btn:hover { background: #100053; border-color: #100051; }")
        buttons.should contain(".ai-btn:visited { color: #100052; }")
        buttons.should contain(".ai-btn.md-btn:hover { border-color: #100030; }")
        buttons.should contain(".docs-resource-bar .resource-btn:hover { border-color: #100030; }")
      end

      it "reads the value of a known declaration from its variable" do
        Docs.use_theme_variables("a {\n  color: #263F6C;\n}").should eq("a {\n  color: var(--link-color);\n}")
      end

      it "finds a rule after a comment, over several lines and inside dark mode" do
        css = <<-CSS
          /* Links */
          .sidebar .current > a,
          .sidebar a:hover {
            color: #866BA6;
          }
          @media (prefers-color-scheme: dark) {
            html, body {
              background: #1b1b1b;
            }
          }
          CSS

        Docs.use_theme_variables(css).should eq(css.sub("#866BA6", "var(--sidebar-link-hover)").sub("#1b1b1b", "var(--body-bg)"))
      end

      it "keeps other properties of a known rule, and other rules" do
        css = "pre {\n  padding: 10px 20px;\n  color: #333;\n}\n.flag {\n  color: red;\n}\n"

        Docs.use_theme_variables(css).should eq(css.sub("#333", "var(--pre-text)"))
      end

      it "removes the one dark border that code blocks and tables share" do
        Docs.use_theme_variables("pre,\ntable {\n  border: 1px solid #353535;\n}").should eq("pre,\ntable {\n  ;\n}")
      end
    end

    it "colors the border of both kinds of button under the pointer, in light and in dark mode" do
      values("--accent-secondary").should eq({"#624288", "#624288"})
      css = Docs::AI_BUTTONS_CSS.gsub(/\s+/, " ")
      css.should contain(".ai-btn.md-btn:hover { border-color: var(--accent-secondary, #624288); }")
      css.should contain(".docs-resource-bar .resource-btn:hover { border-color: var(--accent-secondary, #624288); }")
      signature = ".superclass-hierarchy .superclass a:hover, .other-type a:hover, .entry-summary .signature:hover { border-color: #624288; }"
      apply_theme(Docs.use_theme_variables(signature)).should eq(".superclass-hierarchy .superclass a:hover, .other-type a:hover, .entry-summary .signature:hover { border-color: #100028; }")
    end

    it "colors the border of a signature under the pointer, in light and in dark mode" do
      values("--signature-hover-border").should eq({"#624288", "#b092d4"})
      rule = ".superclass-hierarchy .superclass a:hover, .other-type a:hover, .entry-summary .signature:hover {\n  border-color: #624288;\n}"
      Docs.use_theme_variables(rule).should eq(rule.sub("#624288", "var(--signature-hover-border)"))
    end
  end
end
