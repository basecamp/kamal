module Kamal::Commands::App::Proxy
  delegate :container_name, to: :"config.proxy_boot", prefix: :proxy

  def deploy(target:)
    proxy_exec :deploy, role.container_prefix, *role.proxy.deploy_command_args(target: target)
  end

  def loadbalancer_deploy
    targets, read_targets = config.loadbalancer.targets(role, host).map { |servers| servers.map { |server| proxy_address(server) } }

    args = role.proxy.loadbalancer_deploy_command_args(
      targets: targets, read_targets: read_targets,
      writer_affinity_timeout: config.loadbalancer.writer_affinity_timeout, force: config.loadbalancer.force?)

    proxy_exec :deploy, role.container_prefix, *args
  end

  def remove
    proxy_exec :remove, role.container_prefix
  end

  def live
    proxy_exec :resume, role.container_prefix
  end

  def maintenance(**options)
    proxy_exec :stop, role.container_prefix, *role.proxy.stop_command_args(**options)
  end

  def remove_proxy_app_directory
    remove_directory config.proxy_boot.app_directory
  end

  def create_ssl_directory
    make_directory(File.join(config.proxy_boot.tls_directory, role.name))
  end

  private
    def proxy_address(host)
      hostname = SSHKit::Host.new(host.to_s).hostname
      address = hostname.match?(Resolv::IPv6::Regex) ? "[#{hostname}]" : hostname
      "#{address}:#{config.proxy_run(host)&.http_port || Kamal::Configuration::Proxy::Run::DEFAULT_HTTP_PORT}"
    end

    def proxy_exec(*command)
      docker :exec, proxy_container_name, "kamal-proxy", *command
    end
end
