require "test_helper"

class CliAppVersionHistoryTest < ActiveSupport::TestCase
  test "compares versions with the running one" do
    history = new_history("v3", "v2", "v1", running: "v2")

    assert history.newer_than_current?("v3")
    assert_not history.older_than_current?("v3")

    assert_not history.newer_than_current?("v2")
    assert_not history.older_than_current?("v2")

    assert_not history.newer_than_current?("v1")
    assert history.older_than_current?("v1")
  end

  test "current is the newest version when nothing is running" do
    [ nil, "" ].each do |running|
      history = new_history("v2", "v1", running: running)

      assert_not history.older_than_current?("v2")
      assert history.older_than_current?("v1")
    end
  end

  test "current can be a replaced container" do
    history = new_history("v3", "v2_replaced_0123456789abcdef", "v1", running: "v2_replaced_0123456789abcdef")

    assert history.newer_than_current?("v3")
    assert history.older_than_current?("v1")
  end

  test "available leaves out replaced containers" do
    assert_equal [ "v2", "v1" ], new_history("v2", "v2_replaced_0123456789abcdef", "v1").available
  end

  test "available keeps versions that only resemble replaced containers" do
    assert_equal [ "v1_replaced_logo" ], new_history("v1_replaced_logo").available
  end

  test "unknown versions are neither older nor newer" do
    history = new_history("v1", running: "v1")

    assert_not history.older_than_current?("v2")
    assert_not history.newer_than_current?("v2")
  end

  test "no containers" do
    history = new_history

    assert_empty history.available
    assert_not history.older_than_current?("v1")
  end

  private
    def new_history(*versions, running: nil)
      Kamal::Cli::App::VersionHistory.new(versions, running_version: running)
    end
end
