class Kamal::Configuration::Loadbalancer
  attr_reader :loadbalancer_config

  def initialize(loadbalancer_config)
    @loadbalancer_config = loadbalancer_config.is_a?(Hash) ? loadbalancer_config : { "hosts" => [ loadbalancer_config ] }
  end

  def hosts
    tagged_hosts.keys
  end

  def writers
    loadbalancer_config["writers"]
  end

  def writer_affinity_timeout
    loadbalancer_config["writer_affinity_timeout"]
  end

  def force?
    loadbalancer_config.fetch("force", false)
  end

  def run_config
    loadbalancer_config["run"]
  end

  def local_tags(host)
    tagged_hosts.fetch(host.to_s, [])
  end

  def local_tags?
    tagged_hosts.values.any?(&:present?)
  end

  def targets(role, host)
    if writers
      writer_hosts = role_hosts_tagged(role, [ writers ])
      local_hosts = local_tags(host).any? ? role_hosts_tagged(role, local_tags(host)) : role.hosts
      [ writer_hosts, local_hosts - writer_hosts ]
    else
      [ role.hosts, [] ]
    end
  end

  private
    def tagged_hosts
      @tagged_hosts ||= Array(loadbalancer_config["hosts"]).to_h do |host_config|
        host_config.is_a?(Hash) ? [ host_config.keys.first.to_s, Array(host_config.values.first) ] : [ host_config.to_s, [] ]
      end
    end

    def role_hosts_tagged(role, tags)
      role.hosts.select { |host| (role.host_tags(host) & tags).any? }
    end
end
