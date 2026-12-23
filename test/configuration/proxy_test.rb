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

  test "app servers behind a loadbalancer route by host without TLS and trust forwarded headers" do
    @deploy[:servers] = [ "1.1.1.1", "1.1.1.2" ]
    @deploy[:proxy] = { "loadbalancer" => "lb.example.com", "host" => "example.com", "ssl" => true, "ssl_redirect" => false }

    options = config.role(:web).proxy.deploy_options
    assert_equal [ "example.com" ], options[:host]
    assert_nil options[:tls]
    assert_nil options[:"tls-redirect"]
    assert_equal true, options[:"forward-headers"]
  end

  test "app servers behind a loadbalancer keep forward_headers false" do
    @deploy[:servers] = [ "1.1.1.1", "1.1.1.2" ]
    @deploy[:proxy] = { "loadbalancer" => "lb.example.com", "host" => "example.com", "forward_headers" => false }

    assert_equal false, config.role(:web).proxy.deploy_options[:"forward-headers"]
  end

  test "ssl_acme_cache_path" do
    @deploy[:proxy] = { "host" => "example.com", "ssl" => true, "ssl_acme_cache_path" => "/certificates" }

    assert_equal "/certificates", config.proxy.deploy_options[:"tls-acme-cache-path"]
  end

  test "loadbalancer health check under an unstripped path prefix" do
    @deploy[:proxy] = { "loadbalancer" => "lb1", "host" => "example.com", "path_prefix" => "/api", "strip_path_prefix" => false, "healthcheck" => { "path" => "/api/up" } }
    proxy = config.role(:web).proxy

    assert_equal "/api/up", proxy.loadbalancer_deploy_options[:"health-check-path"]
    assert_equal "/api/up", proxy.deploy_options[:"health-check-path"]
  end

  test "loadbalancer health check outside an unstripped path prefix" do
    @deploy[:proxy] = { "loadbalancer" => "lb1", "host" => "example.com", "path_prefix" => "/api", "strip_path_prefix" => false }

    exception = assert_raises(Kamal::ConfigurationError) { config }
    assert_equal "The healthcheck path of role web must be under its path prefix (/api) for the loadbalancer to reach it with strip_path_prefix: false", exception.message
  end

  test "ssl_acme_cache_path with a loadbalancer is only for the loadbalancer" do
    @deploy[:servers] = [ "1.1.1.1", "1.1.1.2" ]
    @deploy[:proxy] = { "loadbalancer" => "lb.example.com", "host" => "example.com", "ssl" => true, "ssl_acme_cache_path" => "/certificates" }

    assert_nil config.role(:web).proxy.deploy_options[:"tls-acme-cache-path"]
    assert_includes config.role(:web).proxy.loadbalancer_deploy_command_args(targets: [ "1.1.1.1:80" ]), "--tls-acme-cache-path=\"/certificates\""
  end

  test "loadbalancer deploy routes the hosts with TLS to the app servers" do
    @deploy[:servers] = [ "1.1.1.1", "1.1.1.2" ]
    @deploy[:proxy] = {
      "loadbalancer" => "lb.example.com", "host" => "example.com", "ssl" => true,
      "path_prefix" => "/app", "healthcheck" => { "path" => "/health" }
    }

    assert_equal \
      [ "--target=\"1.1.1.1:80,1.1.1.2:80\"", "--host=\"example.com\"", "--tls", "--deploy-timeout=\"30s\"", "--drain-timeout=\"30s\"",
        "--health-check-path=\"/app/health\"", "--buffer-requests", "--buffer-responses", "--path-prefix=\"/app\"",
        "--log-request-header=\"Cache-Control\"", "--log-request-header=\"Last-Modified\"", "--log-request-header=\"User-Agent\"",
        "--health-check-host=\"example.com\"", "--strip-path-prefix=\"false\"" ],
      config.role(:web).proxy.loadbalancer_deploy_command_args(targets: [ "1.1.1.1:80", "1.1.1.2:80" ])
  end

  test "loadbalancer deploy with read targets" do
    @deploy[:proxy] = { "loadbalancer" => "lb.example.com", "host" => "example.com" }

    args = config.role(:web).proxy.loadbalancer_deploy_command_args(targets: [ "1.1.1.1:80" ], read_targets: [ "1.1.1.2:80", "1.1.1.3:80" ], writer_affinity_timeout: 2)
    assert_equal [ "--target=\"1.1.1.1:80\"", "--read-target=\"1.1.1.2:80,1.1.1.3:80\"", "--writer-affinity-timeout=\"2s\"", "--host=\"example.com\"" ], args.first(4)
  end

  test "loadbalancer deploy with force" do
    @deploy[:proxy] = { "loadbalancer" => "lb.example.com", "host" => "example.com" }

    args = config.role(:web).proxy.loadbalancer_deploy_command_args(targets: [ "1.1.1.1:80" ], force: true)
    assert_equal [ "--target=\"1.1.1.1:80\"", "--force", "--host=\"example.com\"" ], args.first(3)
  end

  test "loadbalancer can't be set for a role" do
    @deploy[:servers] = { "web" => { "hosts" => [ "1.1.1.1" ], "proxy" => { "loadbalancer" => "lb.example.com" } } }

    error = assert_raises(Kamal::ConfigurationError) { config }
    assert_equal "servers/web/proxy: A loadbalancer can only be set in the top level proxy config", error.message
  end

  test "loadbalancer with custom certificates" do
    with_test_secrets("secrets" => "CERT_PEM=certificate\nKEY_PEM=private_key") do
      @deploy[:proxy] = { "loadbalancer" => "lb.example.com", "host" => "example.com", "ssl" => { "certificate_pem" => "CERT_PEM", "private_key_pem" => "KEY_PEM" } }

      error = assert_raises(Kamal::ConfigurationError) { config }
      assert_equal "proxy: Custom SSL certificates are not supported with a loadbalancer", error.message
    end
  end

  test "loadbalancer with custom certificates for a role" do
    with_test_secrets("secrets" => "CERT_PEM=certificate\nKEY_PEM=private_key") do
      @deploy[:servers] = { "web" => { "hosts" => [ "1.1.1.1" ], "proxy" => { "host" => "example.com", "ssl" => { "certificate_pem" => "CERT_PEM", "private_key_pem" => "KEY_PEM" } } } }
      @deploy[:proxy] = { "loadbalancer" => "lb.example.com", "host" => "example.com" }

      error = assert_raises(Kamal::ConfigurationError) { config }
      assert_equal "proxy: Custom SSL certificates are not supported with a loadbalancer", error.message
    end
  end

  private
    def config
      Kamal::Configuration.new(@deploy)
    end
end
