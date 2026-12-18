require "test_helper"

class ConfigurationProxyTest < ActiveSupport::TestCase
  setup do
    @deploy = {
      service: "app", image: "dhh/app", registry: { "username" => "dhh", "password" => "secret" },
      builder: { "arch" => "amd64" }, servers: [ "1.1.1.1" ]
    }
  end

  test "ssl with host" do
    @deploy[:proxy] = { "ssl" => true, "host" => "example.com" }
    assert_equal true, config.proxy.ssl?
  end

  test "ssl with multiple hosts passed via host" do
    @deploy[:proxy] = { "ssl" => true, "host" => "example.com,anotherexample.com" }
    assert_equal true, config.proxy.ssl?
  end

  test "ssl with multiple hosts passed via hosts" do
    @deploy[:proxy] = { "ssl" => true, "hosts" => [ "example.com", "anotherexample.com" ] }
    assert_equal true, config.proxy.ssl?
  end

  test "ssl with no host" do
    @deploy[:proxy] = { "ssl" => true }
    assert_raises(Kamal::ConfigurationError) { config.proxy.ssl? }
  end

  test "ssl with both host and hosts" do
    @deploy[:proxy] = { "ssl" => true, host: "example.com", hosts: [ "anotherexample.com" ] }
    assert_raises(Kamal::ConfigurationError) { config.proxy.ssl? }
  end

  test "ssl false" do
    @deploy[:proxy] = { "ssl" => false }
    assert_not config.proxy.ssl?
  end

  test "false not allowed" do
    @deploy[:proxy] = false
    assert_raises(Kamal::ConfigurationError, "proxy: should be a hash") do
      config.proxy
    end
  end

  test "ssl with certificate and private key from secrets" do
    with_test_secrets("secrets" => "CERT_PEM=certificate\nKEY_PEM=private_key") do
      @deploy[:proxy] = {
        "ssl" => {
          "certificate_pem" => "CERT_PEM",
          "private_key_pem" => "KEY_PEM"
        },
        "host" => "example.com"
      }

      proxy = config.proxy
      assert_equal ".kamal/proxy/apps-config/app/tls/cert.pem", proxy.host_tls_cert
      assert_equal ".kamal/proxy/apps-config/app/tls/key.pem", proxy.host_tls_key
      assert_equal "/home/kamal-proxy/.apps-config/app/tls/cert.pem", proxy.container_tls_cert
      assert_equal "/home/kamal-proxy/.apps-config/app/tls/key.pem", proxy.container_tls_key
    end
  end

  test "deploy options with custom ssl certificates" do
    with_test_secrets("secrets" => "CERT_PEM=certificate\nKEY_PEM=private_key") do
      @deploy[:proxy] = {
        "ssl" => {
          "certificate_pem" => "CERT_PEM",
          "private_key_pem" => "KEY_PEM"
        },
        "host" => "example.com"
      }

      proxy = config.proxy
      options = proxy.deploy_options
      assert_equal true, options[:tls]
      assert_equal "/home/kamal-proxy/.apps-config/app/tls/cert.pem", options[:"tls-certificate-path"]
      assert_equal "/home/kamal-proxy/.apps-config/app/tls/key.pem", options[:"tls-private-key-path"]
    end
  end

  test "ssl with certificate and no private key" do
    with_test_secrets("secrets" => "CERT_PEM=certificate") do
      @deploy[:proxy] = {
        "ssl" => {
          "certificate_pem" => "CERT_PEM"
        },
        "host" => "example.com"
      }
      assert_raises(Kamal::ConfigurationError) { config.proxy.ssl? }
    end
  end

  test "ssl with private key and no certificate" do
    with_test_secrets("secrets" => "KEY_PEM=private_key") do
      @deploy[:proxy] = {
        "ssl" => {
          "private_key_pem" => "KEY_PEM"
        },
        "host" => "example.com"
      }
      assert_raises(Kamal::ConfigurationError) { config.proxy.ssl? }
    end
  end

  test "ssl policy" do
    @deploy[:proxy] = { "ssl" => true, "host" => "example.com", "ssl_policy" => "tls13" }
    assert_equal "tls13", config.proxy.deploy_options[:"tls-policy"]
  end

  test "ssl policy not set by default" do
    @deploy[:proxy] = { "ssl" => true, "host" => "example.com" }
    assert_not config.proxy.deploy_options.key?(:"tls-policy")
  end

  test "ssl policy without ssl" do
    @deploy[:proxy] = { "ssl" => true, "host" => "example.com", "ssl_policy" => "tls13" }
    @deploy[:servers] = { "web" => [ "1.1.1.1" ], "api" => { "hosts" => [ "1.1.1.2" ], "proxy" => { "ssl" => false, "path_prefix" => "/api" } } }
    assert_not config.role(:api).proxy.deploy_options.key?(:"tls-policy")
  end

  test "invalid ssl policy" do
    [ "tls11", "", false ].each do |policy|
      @deploy[:proxy] = { "ssl" => true, "host" => "example.com", "ssl_policy" => policy }
      assert_raises(Kamal::ConfigurationError, match: /Invalid ssl_policy: #{Regexp.escape(policy.inspect)}/) { config.proxy }
    end
  end

  test "ssl policy on a role that inherits ssl" do
    @deploy[:proxy] = { "ssl" => true, "host" => "example.com" }
    @deploy[:servers] = { "web" => { "hosts" => [ "1.1.1.1" ], "proxy" => { "ssl_policy" => "tls13" } } }
    assert_equal "tls13", config.role(:web).proxy.deploy_options[:"tls-policy"]
  end

  private
    def config
      Kamal::Configuration.new(@deploy)
    end
end
