require "test_helper"

class ConfigurationBootTest < ActiveSupport::TestCase
  test "no boot config" do
    config = config_with_boot(nil)

    assert_nil config.boot.limit
    assert_nil config.boot.wait
    assert_nil config.boot.parallel_roles
  end

  test "specific limit group strategy" do
    config = config_with_boot("limit" => 3, "wait" => 2)

    assert_equal 3, config.boot.limit
    assert_equal 2, config.boot.wait
  end

  test "percentage-based group strategy" do
    config = config_with_boot("limit" => "50%", "wait" => 2)

    assert_equal 2, config.boot.limit
    assert_equal 2, config.boot.wait
  end

  test "percentage-based group strategy limit is at least 1" do
    config = config_with_boot("limit" => "1%", "wait" => 2)

    assert_equal 1, config.boot.limit
    assert_equal 2, config.boot.wait
  end

  test "percentage-based group strategy ignores accessory hosts" do
    accessories = {
      "db" => { "image" => "mysql:8.0", "host" => "1.1.1.5" },
      "redis" => { "image" => "redis:7", "hosts" => [ "1.1.1.6", "1.1.1.7", "1.1.1.8" ] }
    }
    config = config_with_boot({ "limit" => "50%" }, accessories)

    assert_equal 2, config.boot.limit
  end

  test "parallel_roles" do
    config = config_with_boot("parallel_roles" => true)

    assert_equal true, config.boot.parallel_roles
  end

  private
    def config_with_boot(boot, accessories = nil)
      deploy = {
        service: "app", image: "dhh/app", registry: { "username" => "dhh", "password" => "secret" }, builder: { "arch" => "amd64" },
        servers: { "web" => [ "1.1.1.1", "1.1.1.2" ], "workers" => [ "1.1.1.3", "1.1.1.4" ] },
        boot: boot, accessories: accessories
      }.compact

      Kamal::Configuration.new(deploy)
    end
end
