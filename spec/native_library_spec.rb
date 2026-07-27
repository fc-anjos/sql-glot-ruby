# frozen_string_literal: true

require "fileutils"
require "tmpdir"
require "sqlglot/native_library"

RSpec.describe Sqlglot::NativeLibrary do
  it "finds Unix-prefixed libraries" do
    Dir.mktmpdir do |directory|
      library = File.join(directory, "libsqlglot_rust.so")
      FileUtils.touch(library)

      expect(described_class.find(directory)).to eq(library)
    end
  end

  it "finds unprefixed Windows libraries" do
    Dir.mktmpdir do |directory|
      library = File.join(directory, "sqlglot_rust.dll")
      FileUtils.touch(library)

      expect(described_class.find(directory)).to eq(library)
    end
  end
end
