require "./spec_helper"
require "../../src/commands/docs"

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
  end
end
