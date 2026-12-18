require_relative "test_helper"

class SSHKitDslRolesTest < ActiveSupport::TestCase
  Role = Struct.new(:hosts)

  class Runner
    include SSHKit::DSL

    def on(hosts)
      Array(hosts).each { |host| yield SSHKit::Host.new(host) }
    end
  end

  test "sequential roles match hosts configured with an SSH user" do
    host = "appuser@192.168.12.100"
    role = Role.new([ host ])
    selected = []

    Runner.new.on_roles([ role ], hosts: [ host ], parallel: false) do |current_host, current_role|
      selected << [ current_host.hostname, current_role ]
    end

    assert_equal [ [ "192.168.12.100", role ] ], selected
  end

  test "sequential roles match the configured SSH user and port exactly" do
    host = "appuser@192.168.12.100"
    exact = Role.new([ host ])
    other_user = Role.new([ "otheruser@192.168.12.100" ])
    other_port = Role.new([ "appuser@192.168.12.100:2222" ])
    selected = []

    Runner.new.on_roles([ exact, other_user, other_port ], hosts: [ host ], parallel: false) do |_current_host, current_role|
      selected << current_role
    end

    assert_equal [ exact ], selected
  end
end
