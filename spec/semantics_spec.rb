# frozen_string_literal: true

require "spec_helper"

RSpec.describe "SQLGlot semantic analysis" do
  let(:schema) do
    Sqlglot::MappingSchema.new(
      {
        "cards" => {
          "id" => "INTEGER",
          "project_id" => "INTEGER",
          "title" => "TEXT"
        },
        "efforts" => {
          "id" => "INTEGER",
          "card_id" => "INTEGER"
        }
      },
      dialect: :postgres
    )
  end

  describe Sqlglot::MappingSchema do
    it "preserves nested identifier paths and column order" do
      nested = described_class.new(
        {
          "analytics" => {
            "cards" => {
              "amount" => "DECIMAL(18, 4)",
              "label" => "VARCHAR(255)"
            }
          },
          "events.v2" => {
            "recorded_at" => "TIMESTAMP(6) WITH TIME ZONE"
          }
        },
        dialect: :postgres
      )

      expect(nested.to_native).to eq(
        {
          tables: [
            {
              path: %w[analytics cards],
              columns: [
                {name: "amount", data_type: "DECIMAL(18, 4)"},
                {name: "label", data_type: "VARCHAR(255)"}
              ]
            },
            {
              path: ["events.v2"],
              columns: [
                {
                  name: "recorded_at",
                  data_type: "TIMESTAMP(6) WITH TIME ZONE"
                }
              ]
            }
          ]
        }
      )
      expect(nested.mapping).to be_frozen
    end

    it "accepts an explicit catalog, schema, and table path" do
      explicit = described_class.new(
        {
          %i[warehouse analytics cards] => {
            id: :BIGINT
          }
        },
        dialect: :postgres
      )

      expect(explicit.to_native).to eq(
        {
          tables: [
            {
              path: %w[warehouse analytics cards],
              columns: [{name: "id", data_type: "BIGINT"}]
            }
          ]
        }
      )
    end

    it "rejects paths deeper than catalog, schema, and table" do
      expect {
        described_class.new(
          {"a" => {"b" => {"c" => {"d" => {"id" => "INTEGER"}}}}}
        )
      }.to raise_error(ArgumentError, /one to three identifiers/)
    end

    it "rejects ambiguous mapping depth" do
      expect {
        described_class.new(
          {
            "public" => {
              "cards" => {"id" => "INTEGER"},
              "project_id" => "INTEGER"
            }
          }
        )
      }.to raise_error(ArgumentError, /mix namespaces and columns/)
    end
  end

  describe ".qualify_columns" do
    it "returns the existing SQLGlot statement shape" do
      statement = Sqlglot.parse(
        "SELECT id, title FROM cards WHERE project_id = 42",
        dialect: :postgres
      )

      qualified = Sqlglot.qualify_columns(statement, schema)
      sql = Sqlglot.generate(qualified, dialect: :postgres)

      expect(sql).to include("cards.id")
      expect(sql).to include("cards.title")
      expect(sql).to include("cards.project_id")
    end

    it "raises a semantic error for an invalid SQL type" do
      invalid = Sqlglot::MappingSchema.new(
        {"cards" => {"id" => "NOT A TYPE"}},
        dialect: :postgres
      )
      statement = Sqlglot.parse("SELECT id FROM cards", dialect: :postgres)

      expect {
        Sqlglot.qualify_columns(statement, invalid)
      }.to raise_error(Sqlglot::SemanticError, /qualify/i)
    end
  end

  describe ".build_scope" do
    it "preserves nested sources and correlation" do
      statement = Sqlglot.parse(<<~SQL, dialect: :postgres)
        SELECT cards.id
        FROM cards
        WHERE EXISTS (
          SELECT 1
          FROM efforts
          WHERE efforts.card_id = cards.id
        )
      SQL

      scope = Sqlglot.build_scope(statement)
      inner = scope.subquery_scopes.fetch(0)
      cards = scope.sources.fetch("cards")

      expect(scope.scope_type).to eq(:root)
      expect(cards.kind).to eq(:table)
      expect(cards.table.qualified_name).to eq("cards")
      expect(inner.scope_type).to eq(:subquery)
      expect(inner.is_correlated).to be(true)
      expect(inner.external_columns).to include(
        Sqlglot::ColumnRef.new(table: "cards", name: "id")
      )
      expect(inner.sources.keys).to eq(["efforts"])
      expect(scope.child_scopes).to eq([inner])
      expect(scope.walk.to_a).to eq([scope, inner])
    end

    it "exposes a CTE as a scoped source" do
      statement = Sqlglot.parse(<<~SQL, dialect: :postgres)
        WITH active_cards AS (
          SELECT id, project_id FROM cards
        )
        SELECT active_cards.id FROM active_cards
      SQL

      scope = Sqlglot.build_scope(statement)

      expect(scope.sources.fetch("active_cards").kind).to eq(:scope)
      expect(scope.cte_scopes.fetch(0).scope_type).to eq(:cte)
      expect(scope.cte_scopes.fetch(0).sources.keys).to eq(["cards"])
    end
  end
end
