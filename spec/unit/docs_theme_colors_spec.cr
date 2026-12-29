require "./spec_helper"
require "../../src/commands/docs"

# The value of a theme variable in light and in dark mode.
private def values(variable : String) : {String?, String?}
  light, dark = Shards::Commands::Docs::CSS_VARIABLES.split("@media").map(&.match(/#{variable}: ([^;]+);/).try(&.[1]))
  {light, dark || light}
end

module Shards::Commands
  describe Docs do
    describe ".use_theme_variables" do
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
    end

    it "colors the border of a signature under the pointer, in light and in dark mode" do
      values("--signature-hover-border").should eq({"#624288", "#b092d4"})
      rule = ".superclass-hierarchy .superclass a:hover, .other-type a:hover, .entry-summary .signature:hover {\n  border-color: #624288;\n}"
      Docs.use_theme_variables(rule).should eq(rule.sub("#624288", "var(--signature-hover-border)"))
    end
  end
end
