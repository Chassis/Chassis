# Install the main packages we need.
class chassis {
	if ! defined(Package['nginx']) {
		package {'nginx':
			ensure => latest
		}
	}

	if ! defined(Package['curl']) {
		package {'curl':
			ensure => latest
		}
	}

	if ! defined(Package['sendmail']) {
		package {'sendmail':}
	}

	if ! defined(Exec['systemctl-daemon-reload']) {
		exec {'systemctl-daemon-reload':
			refreshonly => true,
			path        => '/bin',
			command     => 'systemctl daemon-reload',
		}
	}

	# Resolute Raccoon configurations.
	if $facts['os']['distro']['codename'] == 'resolute' {
		# By default every boot waits two minutes for a DNS check that never finishes,
		# so wait for a working network connection instead.
		file { '/etc/systemd/system/systemd-networkd-wait-online.service.d':
			ensure => directory,
		}
		file { '/etc/systemd/system/systemd-networkd-wait-online.service.d/zz-chassis.conf':
			content => "[Service]\nExecStart=\nExecStart=/usr/lib/systemd/systemd-networkd-wait-online --any --timeout=30\n",
			notify  => Exec['systemctl-daemon-reload'],
		}

		# This is installed with sendmail, but it's only for Postfix and it crashes with Python 3.14.
		service { 'postfix-mta-sts-resolver':
			ensure  => stopped,
			enable  => false,
			require => Package['sendmail'],
		}
	}

	exec {'restart-avahi':
		path        => '/bin',
		command     => 'systemctl restart avahi-daemon.service',
	}

	service { 'nginx':
		ensure     => running,
		enable     => true,
		hasrestart => true,
		restart    => '/etc/init.d/nginx reload',
		require    => Package['nginx']
	}

	file {['/etc/nginx', '/etc/nginx/sites-available', '/etc/nginx/sites-enabled']:
		ensure => directory
	}

	file {'/etc/nginx/nginx.conf':
		content => template('chassis/nginx.conf.erb'),
		require => Package['nginx'],
		notify  => Service['nginx']
	}
}
