require "active_support/ordered_options"
require "active_support/core_ext/string/inquiry"
require "active_support/core_ext/module/delegation"
require "active_support/core_ext/hash/keys"
require "erb"
require "net/ssh/proxy/jump"

class Kamal::Configuration
  HOOKS_OUTPUT_LEVELS = [ :quiet, :verbose ].freeze

  delegate :service, :labels, :hooks_path, to: :raw_config, allow_nil: true
  delegate :argumentize, :optionize, to: Kamal::Utils

  attr_reader :destination, :raw_config, :secrets
  attr_reader :accessories, :aliases, :boot, :builder, :env, :logging, :output, :proxy, :proxy_boot, :servers, :ssh, :sshkit, :registry

  include Validation

  class << self
    def create_from(config_file:, destination: nil, version: nil)
      raw_config = load_raw_config(config_file: config_file, destination: destination)

      new raw_config, destination: destination, version: version
    end

    def load_raw_config(config_file:, destination: nil)
      # Alias resolution uses load_raw_config before create_from, so set ENV here.
      ENV["KAMAL_DESTINATION"] = destination

      load_config_files(config_file, *destination_config_file(config_file, destination))
    end

    private
      def load_config_files(*files)
        files.inject({}) { |config, file| config.deep_merge! load_config_file(file) }
      end

      def load_config_file(file)
        if file.exist?
          # Newer Psych doesn't load aliases by default
          load_method = YAML.respond_to?(:unsafe_load) ? :unsafe_load : :load
          template = File.read(file)
          rendered = ERB.new(template, trim_mode: "-").result
          YAML.send(load_method, rendered).symbolize_keys
        else
          raise "Configuration file not found in #{file}"
        end
      end

      def destination_config_file(base_config_file, destination)
        base_config_file.sub_ext(".#{destination}.yml") if destination
      end
  end

  def initialize(raw_config, destination: nil, version: nil, validate: true)
    @raw_config = ActiveSupport::InheritableOptions.new(raw_config)
    @destination = destination
    @declared_version = version

    validate! raw_config, example: validation_yml.symbolize_keys, context: "", with: Kamal::Configuration::Validator::Configuration

    @secrets = Kamal::Secrets.new(destination: destination, secrets_path: secrets_path)

    # Eager load config to validate it, these are first as they have dependencies later on
    @servers = Servers.new(config: self)
    @registry = Registry.new(config: @raw_config, secrets: secrets)

    @accessories = @raw_config.accessories&.keys&.collect { |name| Accessory.new(name, config: self) } || []
    @aliases = @raw_config.aliases&.keys&.to_h { |name| [ name, Alias.new(name, config: self) ] } || {}
    @boot = Boot.new(config: self)
    @builder = Builder.new(config: self)
    @env = Env.new(config: @raw_config.env || {}, secrets: secrets)

    @logging = Logging.new(logging_config: @raw_config.logging)
    @output = Output.new(config: self)
    @proxy = Proxy.new(config: self, proxy_config: @raw_config.proxy, secrets: secrets)
    @proxy_boot = Proxy::Boot.new(config: self)
    @ssh = Ssh.new(config: self)
    @sshkit = Sshkit.new(config: self)

    ensure_destination_if_required
    ensure_required_keys_present
    ensure_valid_kamal_version
    ensure_retain_containers_valid
    ensure_valid_service_name
    ensure_no_traefik_reboot_hooks
    ensure_one_host_for_ssl_roles
    ensure_unique_hosts_for_ssl_roles
    ensure_local_registry_remote_builder_has_ssh_url
    ensure_no_conflicting_proxy_runs
    ensure_valid_loadbalancer
    ensure_valid_hooks_output!
  end

  def version=(version)
    @declared_version = version
  end

  def version
    @declared_version.presence || ENV["VERSION"] || git_version
  end

  def abbreviated_version
    if version
      # Don't abbreviate <sha>_uncommitted_<etc>
      if version.include?("_")
        version
      else
        version[0...7]
      end
    end
  end

  def minimum_version
    raw_config.minimum_version
  end

  def service_and_destination
    [ service, destination ].compact.join("-")
  end

  def roles
    servers.roles
  end

  def role(name)
    roles.detect { |r| r.name == name.to_s }
  end

  def accessory(name)
    accessories.detect { |a| a.name == name.to_s }
  end

  def all_hosts
    [ *(roles + accessories).flat_map(&:hosts), *loadbalancer_hosts ].uniq
  end

  def host_roles(host)
    roles.select { |role| role.hosts.include?(host) }
  end

  def host_accessories(host)
    accessories.select { |accessory| accessory.hosts.include?(host) }
  end

  def app_hosts
    roles.flat_map(&:hosts).uniq
  end

  def primary_host
    primary_role&.primary_host
  end

  def primary_role_name
    raw_config.primary_role || "web"
  end

  def primary_role
    role(primary_role_name)
  end

  def allow_empty_roles?
    raw_config.allow_empty_roles
  end

  def proxy_roles
    roles.select(&:running_proxy?)
  end

  def proxy_role_names
    proxy_roles.flat_map(&:name)
  end

  def proxy_accessories
    accessories.select(&:running_proxy?)
  end

  def proxy_hosts
    [ *proxy_roles.flat_map(&:hosts), *proxy_accessories.flat_map(&:hosts), *loadbalancer_hosts ].uniq
  end

  def loadbalancer
    if defined?(@loadbalancer)
      @loadbalancer
    else
      loadbalancer_config = raw_config.proxy.try(:[], "loadbalancer")
      @loadbalancer = Loadbalancer.new(loadbalancer_config) if loadbalancer_config
    end
  end

  def loadbalancer_hosts
    loadbalancer&.hosts || []
  end

  def image
    name = raw_config&.image.presence
    name ||= raw_config&.service if registry.local?

    name
  end

  def proxy_run(host)
    # We validate that all the config are identical for a host
    proxy_runs(host.to_s).first
  end

  def repository
    [ registry.server, image ].compact.join("/")
  end

  def absolute_image
    "#{repository}:#{version}"
  end

  def latest_image
    "#{repository}:#{latest_tag}"
  end

  def latest_tag
    [ "latest", *destination ].join("-")
  end

  def service_with_version
    "#{service}-#{version}"
  end

  def require_destination?
    raw_config.require_destination
  end

  def retain_containers
    raw_config.retain_containers || 5
  end

  def volume_args
    if raw_config.volumes.present?
      argumentize "--volume", raw_config.volumes
    else
      []
    end
  end

  def logging_args
    logging.args
  end

  def readiness_delay
    raw_config.readiness_delay || 7
  end

  def deploy_timeout
    raw_config.deploy_timeout || 30
  end

  def drain_timeout
    raw_config.drain_timeout || 30
  end

  def stop_timeout
    raw_config.stop_timeout
  end

  def run_directory
    ".kamal"
  end

  def apps_directory
    File.join run_directory, "apps"
  end

  def app_directory
    File.join apps_directory, service_and_destination
  end

  def env_directory
    File.join app_directory, "env"
  end

  def assets_directory
    File.join app_directory, "assets"
  end

  def hooks_path
    raw_config.hooks_path || ".kamal/hooks"
  end

  def secrets_path
    raw_config.secrets_path || ".kamal/secrets"
  end

  def asset_path
    raw_config.asset_path
  end

  def error_pages_path
    raw_config.error_pages_path
  end

  def env_tags
    @env_tags ||= if (tags = raw_config.env&.[]("tags"))
      tags.collect { |name, config| Env::Tag.new(name, config: config, secrets: secrets) }
    else
      []
    end
  end

  def env_tag(name)
    env_tags.detect { |t| t.name == name.to_s }
  end

  def hooks_output_for(hook)
    case raw_config.hooks_output
    when Symbol, String
      raw_config.hooks_output.to_sym
    when Hash
      raw_config.hooks_output[hook]&.to_sym
    end
  end

  def to_h
    {
      roles: role_names,
      hosts: all_hosts,
      primary_host: primary_host,
      version: version,
      repository: repository,
      absolute_image: absolute_image,
      service_with_version: service_with_version,
      volume_args: volume_args,
      ssh_options: ssh.to_h,
      sshkit: sshkit.to_h,
      builder: builder.to_h,
      accessories: raw_config.accessories,
      logging: logging_args
    }.compact
  end

  private
    # Will raise ArgumentError if any required config keys are missing
    def ensure_destination_if_required
      if require_destination? && destination.nil?
        raise ArgumentError, "You must specify a destination"
      end

      true
    end

    def ensure_required_keys_present
      %i[ service registry ].each do |key|
        raise Kamal::ConfigurationError, "Missing required configuration for #{key}" unless raw_config[key].present?
      end

      raise Kamal::ConfigurationError, "Missing required configuration for image" if image.blank?

      if raw_config.servers.nil?
        raise Kamal::ConfigurationError, "No servers or accessories specified" unless raw_config.accessories.present?
      else
        unless role(primary_role_name).present?
          raise Kamal::ConfigurationError, "The primary_role #{primary_role_name} isn't defined"
        end

        if primary_role.hosts.empty?
          raise Kamal::ConfigurationError, "No servers specified for the #{primary_role.name} primary_role"
        end

        unless allow_empty_roles?
          roles.each do |role|
            if role.hosts.empty?
              raise Kamal::ConfigurationError, "No servers specified for the #{role.name} role. You can ignore this with allow_empty_roles: true"
            end
          end
        end
      end

      true
    end

    def ensure_valid_service_name
      raise Kamal::ConfigurationError, "Service name can only include alphanumeric characters, hyphens, and underscores" unless raw_config[:service] =~ /^[a-z0-9_-]+$/i

      true
    end

    def ensure_valid_kamal_version
      if minimum_version && Gem::Version.new(minimum_version) > Gem::Version.new(Kamal::VERSION)
        raise Kamal::ConfigurationError, "Current version is #{Kamal::VERSION}, minimum required is #{minimum_version}"
      end

      true
    end

    def ensure_retain_containers_valid
      raise Kamal::ConfigurationError, "Must retain at least 1 container" if retain_containers < 1

      true
    end

    def ensure_no_traefik_reboot_hooks
      hooks = %w[ pre-traefik-reboot post-traefik-reboot ].select { |hook_file| File.exist?(File.join(hooks_path, hook_file)) }

      if hooks.any?
        raise Kamal::ConfigurationError, "Found #{hooks.join(", ")}, these should be renamed to (pre|post)-proxy-reboot"
      end

      true
    end

    def ensure_one_host_for_ssl_roles
      roles.each(&:ensure_one_host_for_ssl)

      true
    end

    def ensure_unique_hosts_for_ssl_roles
      hosts = roles.select(&:ssl?).flat_map { |role| role.proxy.hosts }
      duplicates = hosts.tally.filter_map { |host, count| host if count > 1 }

      raise Kamal::ConfigurationError, "Different roles can't share the same host for SSL: #{duplicates.join(", ")}" if duplicates.any?

      true
    end

    def ensure_local_registry_remote_builder_has_ssh_url
      if registry.local? && builder.remote?
        unless URI(builder.remote).scheme == "ssh"
          raise Kamal::ConfigurationError, "Local registry with remote builder requires an SSH URL (e.g., ssh://user@host)"
        end
      end

      true
    end

    def ensure_no_conflicting_proxy_runs
      all_hosts.each do |host|
        run_configs = proxy_runs(host)
        if run_configs.uniq.size > 1
          raise Kamal::ConfigurationError, "Conflicting proxy run configurations for host #{host}"
        end
      end
    end

    def ensure_valid_loadbalancer
      if loadbalancer
        if loadbalancer_hosts.empty? || loadbalancer_hosts.any?(&:blank?)
          raise Kamal::ConfigurationError, "A loadbalancer needs at least one host"
        end

        if (unpublished = proxy_roles.flat_map(&:hosts).uniq.select { |host| proxy_run(host)&.publish? == false }).any?
          raise Kamal::ConfigurationError, "The proxy must publish its ports for the loadbalancer to reach it, found publish: false on #{unpublished.join(", ")}"
        end

        if (unpublished = loadbalancer_hosts.select { |host| proxy_run(host)&.publish? == false }).any?
          raise Kamal::ConfigurationError, "The loadbalancer's proxy must publish its ports to receive requests, found publish: false on #{unpublished.join(", ")}"
        end

        if (shared = loadbalancer_hosts & (roles + accessories).flat_map(&:hosts)).any?
          raise Kamal::ConfigurationError, "Loadbalancer hosts can't also be used by a role or an accessory: #{shared.join(", ")}"
        end

        if loadbalancer.local_tags? && !loadbalancer.writers
          raise Kamal::ConfigurationError, "Loadbalancer hosts can only be tagged with the servers to read from when writers are set"
        end

        tagged_roles = proxy_roles.reject { |role| role.hosts.empty? }.to_h { |role| [ role, role.hosts.flat_map { |host| role.host_tags(host) } ] }

        tagged_roles.each do |role, server_tags|
          if (missing = Array(loadbalancer.writers) - server_tags).any?
            raise Kamal::ConfigurationError, "No servers in role #{role.name} are tagged #{missing.join(", ")} for the loadbalancer writers"
          end
        end

        if (missing = loadbalancer_hosts.flat_map { |host| loadbalancer.local_tags(host) }.uniq - tagged_roles.values.flatten).any?
          raise Kamal::ConfigurationError, "No servers in the proxy roles are tagged #{missing.join(", ")} for the loadbalancer"
        end

        tagged_roles.each_key do |role|
          unless role.proxy.loadbalancer_health_check_routable?
            raise Kamal::ConfigurationError, "The healthcheck path of role #{role.name} must be under its path prefix (#{role.proxy.path_prefixes.join(", ")}) for the loadbalancer to reach it with strip_path_prefix: false"
          end
        end

        routes = proxy_roles.reject { |role| role.hosts.empty? }.flat_map do |role|
          (role.proxy.hosts.presence || [ nil ]).product(role.proxy.path_prefixes.presence || [ "/" ]).map { |route| [ route, role.name ] }
        end

        routes.group_by(&:first).each do |(host, path_prefix), entries|
          if (role_names = entries.map(&:last).uniq).many?
            raise Kamal::ConfigurationError, "Roles #{role_names.join(", ")} can't share the same host (#{host || "any"}) and path prefix (#{path_prefix}) behind a loadbalancer"
          end
        end
      end

      true
    end

    def proxy_runs(host)
      if loadbalancer_hosts.include?(host)
        [ loadbalancer_run || proxy.run ].compact
      else
        (host_roles(host) + host_accessories(host)).map(&:proxy).compact.map(&:run).compact
      end
    end

    def loadbalancer_run
      if loadbalancer&.run_config
        @loadbalancer_run ||= Proxy::Run.new(self, run_config: (proxy.run&.run_config || {}).deep_merge(loadbalancer.run_config), context: "proxy/loadbalancer/run")
      end
    end

    def role_names
      raw_config.servers.is_a?(Array) ? [ "web" ] : raw_config.servers.keys.sort
    end

    def ensure_valid_hooks_output!
      case raw_config.hooks_output
      when Symbol, String
        validate_hooks_output_level!(raw_config.hooks_output.to_sym)
      when Hash
        raw_config.hooks_output.each { |hook, level| validate_hooks_output_level!(level.to_sym, hook) }
      end
    end

    def validate_hooks_output_level!(level, hook = nil)
      return if HOOKS_OUTPUT_LEVELS.include?(level)
      context = hook ? " for hook '#{hook}'" : ""
      raise Kamal::ConfigurationError, "Invalid hooks_output '#{level}'#{context}, must be one of: #{HOOKS_OUTPUT_LEVELS.join(', ')}"
    end

    def git_version
      @git_version ||=
        if Kamal::Git.used?
          if Kamal::Git.uncommitted_changes.present? && !builder.git_clone?
            uncommitted_suffix = "_uncommitted_#{SecureRandom.hex(8)}"
          end
          [ Kamal::Git.revision, uncommitted_suffix ].compact.join
        else
          raise "Can't use commit hash as version, no git repository found in #{Dir.pwd}"
        end
    end
end
