# frozen_string_literal: true

module Sqlglot
  ColumnRef = Data.define(:table, :name) do
    def self.from_native(value)
      new(table: value["table"], name: value.fetch("name"))
    end
  end

  TableRef = Data.define(
    :catalog,
    :schema,
    :name,
    :alias,
    :name_quote_style,
    :alias_quote_style
  ) do
    def self.from_native(value)
      new(
        catalog: value["catalog"],
        schema: value["schema"],
        name: value.fetch("name"),
        alias: value["alias"],
        name_quote_style: value["name_quote_style"],
        alias_quote_style: value["alias_quote_style"]
      )
    end

    def qualified_name
      [catalog, schema, name].compact.reject(&:empty?).join(".")
    end
  end

  Source = Data.define(:kind, :table, :scope) do
    def self.from_native(value)
      case value.fetch("kind")
      when "table"
        new(
          kind: :table,
          table: TableRef.from_native(value.fetch("table")),
          scope: nil
        )
      when "scope"
        new(
          kind: :scope,
          table: nil,
          scope: Scope.from_native(value.fetch("scope"))
        )
      else
        raise KeyError, "Unknown SQLGlot source kind: #{value["kind"].inspect}"
      end
    end
  end

  Scope = Data.define(
    :scope_type,
    :sources,
    :columns,
    :external_columns,
    :derived_table_scopes,
    :subquery_scopes,
    :union_scopes,
    :cte_scopes,
    :selected_sources,
    :is_correlated
  ) do
    def self.from_native(value)
      new(
        scope_type: value.fetch("scope_type").to_sym,
        sources: sources_from_native(value.fetch("sources")),
        columns: columns_from_native(value.fetch("columns")),
        external_columns: columns_from_native(value.fetch("external_columns")),
        derived_table_scopes: scopes_from_native(
          value.fetch("derived_table_scopes")
        ),
        subquery_scopes: scopes_from_native(value.fetch("subquery_scopes")),
        union_scopes: scopes_from_native(value.fetch("union_scopes")),
        cte_scopes: scopes_from_native(value.fetch("cte_scopes")),
        selected_sources: sources_from_native(value.fetch("selected_sources")),
        is_correlated: value.fetch("is_correlated")
      )
    end

    def child_scopes
      derived_table_scopes + subquery_scopes + union_scopes + cte_scopes
    end

    def walk(&block)
      return enum_for(:walk) unless block

      yield self
      child_scopes.each { |child| child.walk(&block) }
    end

    class << self
      private

      def columns_from_native(value)
        value.map { |column| ColumnRef.from_native(column) }.freeze
      end

      def sources_from_native(value)
        value.to_h.transform_values { |source| Source.from_native(source) }
          .freeze
      end

      def scopes_from_native(value)
        value.map { |scope| from_native(scope) }.freeze
      end
    end
  end

  class MappingSchema
    attr_reader :dialect, :mapping

    def initialize(mapping = {}, dialect: nil)
      @dialect = Dialect.resolve(dialect) || "ansi"
      @mapping = deep_freeze(stringify_mapping(mapping.to_h))
      @tables = flatten_tables(@mapping).freeze
      freeze
    end

    def to_native
      {
        tables: @tables.map do |path, columns|
          {
            path: path,
            columns: columns.map do |name, data_type|
              {name: name, data_type: data_type}
            end
          }
        end
      }
    end

    private

    def flatten_tables(node, prefix = [])
      node.each_with_object([]) do |(name, value), tables|
        path = prefix + Array(name)
        unless (1..3).cover?(path.length)
          raise ArgumentError,
                "Schema table paths must contain one to three identifiers: " \
                "#{path.inspect}"
        end

        if column_mapping?(value)
          columns = value.map { |column, data_type| [column, data_type.to_s] }
          tables << [path.freeze, columns.freeze]
        else
          tables.concat(flatten_tables(value, path))
        end
      end
    end

    def column_mapping?(value)
      return true if value.empty?

      nested = value.values.count { |item| item.is_a?(Hash) }
      return false if nested == value.length
      return true if nested.zero?

      raise ArgumentError,
            "Schema mappings cannot mix namespaces and columns at one level"
    end

    def stringify_mapping(value)
      value.each_with_object({}) do |(key, item), result|
        string_key =
          if key.is_a?(Array)
            key.map { |part| part.to_s.freeze }.freeze
          else
            key.to_s
          end
        result[string_key] =
          if item.is_a?(Hash)
            stringify_mapping(item)
          else
            item.to_s
          end
      end
    end

    def deep_freeze(value)
      value.each do |key, item|
        key.freeze
        item.is_a?(Hash) ? deep_freeze(item) : item.freeze
      end
      value.freeze
    end
  end

  class << self
    # Qualify column references and expand wildcards using +schema+.
    #
    # @param statement [Hash] AST returned by {.parse}
    # @param schema [MappingSchema]
    # @return [Hash] qualified SQLGlot AST
    def qualify_columns(statement, schema)
      JSON.parse(
        Native.qualify_columns(
          JSON.generate(statement),
          JSON.generate(schema.to_native),
          schema.dialect
        )
      )
    end

    # Build the semantic scope tree for a parsed statement.
    #
    # @param statement [Hash] AST returned by {.parse}
    # @return [Scope]
    def build_scope(statement)
      Scope.from_native(
        JSON.parse(Native.build_scope(JSON.generate(statement)))
      )
    end
  end
end
