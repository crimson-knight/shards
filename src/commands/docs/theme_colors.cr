module Shards
  module Commands
    class Docs < Command
      private SIGNATURE = {
        "font-family"      => "var(--code-font)",
        "background-color" => "var(--signature-bg)",
        "color"            => "var(--signature-color)",
        "border"           => "1px solid var(--signature-border)",
      }

      private SIGNATURE_HOVER = {
        "background"   => "var(--signature-hover-bg)",
        "border-color" => "var(--signature-hover-border)",
      }

      # The declarations of Crystal's stylesheet that take their value from a
      # variable of `CSS_VARIABLES`: selector, property, new value. An empty
      # value removes the declaration. Selectors are written on one line, as
      # `.use_theme_variables` compares them.
      THEMED_DECLARATIONS = {
        "html, body" => {"background" => "var(--body-bg)"},
        "body"       => {
          "font-family" => "var(--body-font)",
          "color"       => "var(--body-text)",
        },
        "a"                       => {"color" => "var(--link-color)"},
        "a:visited"               => {"color" => "var(--link-visited)"},
        ".main-content a:visited" => {"color" => "var(--link-visited)"},
        "h1, h2, h3, h4, h5, h6"  => {"color" => "var(--heading-color)"},
        "h2"                      => {"border-bottom" => "1px solid var(--h2-border)"},
        "h1.type-name"            => {
          "color"            => "var(--type-name-color)",
          "background-color" => "var(--type-name-bg)",
          "border"           => "1px solid var(--type-name-border)",
        },

        ".sidebar" => {
          "width"            => "var(--sidebar-width)",
          "color"            => "var(--sidebar-text)",
          "background-color" => "var(--sidebar-bg)",
          "box-shadow"       => "inset -3px 0 4px var(--sidebar-shadow)",
        },
        ".sidebar input"                          => {"box-shadow" => "0px 3px 5px var(--sidebar-input-shadow)"},
        ".sidebar input:focus"                    => {"box-shadow" => "0px 5px 6px var(--sidebar-input-focus-shadow)"},
        ".sidebar a:focus"                        => {"outline" => "1px solid var(--sidebar-focus-outline)"},
        ".sidebar .current > a, .sidebar a:hover" => {"color" => "var(--sidebar-link-hover)"},
        ".project-name"                           => {"color" => "var(--project-name-color)"},

        ".kind"        => {"color" => "var(--kind-color)"},
        ".entry-const" => {"font-family" => "var(--code-font)"},

        ".superclass-hierarchy .superclass a, .other-type a, .entry-summary .signature" => SIGNATURE,
        ".superclass-hierarchy .superclass a, .superclass-hierarchy .superclass a:visited, .other-type a, " \
        ".other-type a:visited, .entry-summary .signature, .entry-summary a:visited" => SIGNATURE,
        ".entry-detail .signature"                                                                        => SIGNATURE,
        ".superclass-hierarchy .superclass a:hover, .other-type a:hover, .entry-summary .signature:hover" => SIGNATURE_HOVER,
        ".entry-detail:target .signature"                                                                 => {
          "background-color" => "var(--accent-highlight)",
          "border"           => "1px solid var(--signature-hover-border)",
        },
        ".entry-detail .signature .method-permalink" => {"color" => "var(--permalink-color)"},

        ".methods-inherited a"                               => {"color" => "var(--inherited-link)"},
        ".methods-inherited a, .methods-inherited a:visited" => {"color" => "var(--inherited-link)"},
        ".methods-inherited a:hover"                         => {"color" => "var(--inherited-link-hover)"},
        ".methods-inherited .tooltip>span"                   => {"background" => "var(--inherited-tooltip-bg)"},
        ".methods-inherited .tooltip *"                      => {"color" => "var(--accent-primary)"},

        "pre" => {
          "color"      => "var(--pre-text)",
          "background" => "var(--pre-bg)",
          "border"     => "1px solid var(--pre-border)",
        },
        "table" => {
          "background" => "var(--pre-bg)",
          "border"     => "1px solid var(--table-border)",
        },
        # Crystal's dark mode gives both one border. Without that line each
        # keeps the variable of its own rule above, which has a dark value.
        "pre, table" => {
          "color"      => "var(--pre-text)",
          "background" => "var(--pre-bg)",
          "border"     => "",
        },
        "table th"         => {"border-bottom" => "1px solid var(--table-border)"},
        "code"             => {"font-family" => "var(--code-font)"},
        ":not(pre) > code" => {"background-color" => "var(--code-bg)"},
        ":not(pre)>code"   => {"background-color" => "var(--code-bg)"},

        ".c" => {"color" => "var(--syntax-comment)"},
        ".n" => {"color" => "var(--syntax-number)"},
        ".t" => {"color" => "var(--syntax-type)"},
        ".s" => {"color" => "var(--syntax-string)"},
        ".i" => {"color" => "var(--syntax-interpolation)"},
        ".k" => {"color" => "var(--syntax-keyword)"},
        ".o" => {"color" => "var(--syntax-operator)"},
        ".m" => {"color" => "var(--syntax-method)"},

        ".search-result.current" => {
          "border-left-color" => "var(--search-current-border)",
          "background-color"  => "var(--search-current-bg)",
        },
        ".search-result.current:hover, .search-result.current:focus" => {"border-left-color" => "var(--sidebar-link-hover)"},
        ".search-result:not(.current):hover .search-result__title > a, " \
        ".search-result:not(.current):focus .search-result__title > a, .search-result__title > a:focus" => {"color" => "var(--sidebar-link-hover)"},
        ".search-result__title > a > .args" => {"color" => "var(--search-args-color)"},
      }

      # One innermost rule of a stylesheet: what stands before `{`, and its declarations.
      private CSS_RULE = /([^{}]+)\{([^{}]*)\}/

      private CSS_DECLARATION = /([\w-]+)(\s*:\s*)([^;{}]+)/

      # Returns *stylesheet* (Crystal's own `css/style.css`) with the values
      # in `THEMED_DECLARATIONS` read from theme variables. Every rule keeps
      # its place, so a `docs-theme/style.css` with selectors overrides the
      # same rules as before.
      #
      # ```
      # Docs.use_theme_variables("a {\n  color: #263F6C;\n}") # => "a {\n  color: var(--link-color);\n}"
      # ```
      def self.use_theme_variables(stylesheet : String) : String
        stylesheet.gsub(CSS_RULE) do |rule, rule_match|
          selector = rule_match[1].gsub(/\/\*.*?\*\//m, "").strip.gsub(/\s+/, " ")
          themed = THEMED_DECLARATIONS[selector]?
          next rule unless themed

          declarations = rule_match[2].gsub(CSS_DECLARATION) do |declaration, match|
            value = themed[match[1]]?
            next declaration unless value
            value.empty? ? "" : "#{match[1]}#{match[2]}#{value}"
          end
          "#{rule_match[1]}{#{declarations}}"
        end
      end
    end
  end
end
