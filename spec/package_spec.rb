# frozen_string_literal: true

RSpec.describe "source gem packaging" do
  it "excludes compiled native libraries" do
    gemspec = Gem::Specification.load(File.expand_path("../sqlglot.gemspec", __dir__))

    expect(gemspec.files.grep(%r{\Alib/sqlglot/(?:lib)?sqlglot_rust\.(?:so|dylib|dll)\z})).to be_empty
  end

  it "excludes the cloned Rust repository" do
    gemspec = Gem::Specification.load(File.expand_path("../sqlglot.gemspec", __dir__))

    expect(gemspec.files.grep(%r{\Aext/sqlglot_rust/sql-glot-rust/})).to be_empty
  end
end
