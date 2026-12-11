package Plugins::TIDALConnect::Plugin;

use strict;
use base qw(Slim::Plugin::Base);
use AnyEvent;
use File::Spec;
use Slim::Utils::Prefs;
use Slim::Utils::Network;

my $prefs = preferences('plugin.tidalconnect');
my ($timer, $tls, $discovery, $address, $error);
my %players;

sub initPlugin {
	my $class = shift;
	$class->SUPER::initPlugin(@_);
	if (main::WEBUI) {
		require Plugins::TIDALConnect::Settings;
		Plugins::TIDALConnect::Settings->new;
	}
}

sub postinitPlugin {
	my $dir = prefsDir();
	if (hasCertificate()) {
		eval {
			require Plugins::TIDALConnect::Certificate;
			$tls = Plugins::TIDALConnect::Certificate::context(Plugins::TIDALConnect::Certificate::path($dir));
			1;
		} or $error = 'PLUGIN_TIDAL_CONNECT_BAD_PEM';
	}
	$timer = AE::timer 0, 4, \&syncPlayers;
}

sub shutdownPlugin {
	undef $timer;
	_stopAll();
	undef $tls;
}

sub installCertificate {
	my ($pem) = @_;
	require Plugins::TIDALConnect::Certificate;
	my $context = Plugins::TIDALConnect::Certificate::install(prefsDir(), $pem);
	_stopAll();
	$tls = $context;
	$error = undef;
}

sub removeCertificate {
	my $path = File::Spec->catfile(prefsDir(), 'tidalconnect-device.pem');
	unlink($path) or die 'cannot remove certificate' if -e $path;
	_stopAll();
	$tls = $error = undef;
}

sub syncPlayers {
	return unless $tls;
	my %wanted = usable() ? map { $_->id => $_ } grep { $_->connected && enabled($_) } Slim::Player::Client::clients() : ();
	my $ip = Slim::Utils::Network::serverAddr();
	$ip = Slim::Utils::Network::hostAddr() if !$ip || $ip eq '0.0.0.0';
	_stopAll() if $address && $address ne $ip;
	for my $id (keys %players) {
		_stop($id) if !$wanted{$id} || $wanted{$id}->name ne $players{$id}->name;
	}
	if (!%wanted) { _stopAll(); $error = undef; return }
	my $ok = eval {
		require Plugins::TIDALConnect::Discovery;
		require Plugins::TIDALConnect::Renderer;
		$discovery ||= Plugins::TIDALConnect::Discovery->new($ip);
		$address = $ip;
		for my $id (keys %wanted) {
			next if $players{$id};
			my $r = Plugins::TIDALConnect::Renderer->new($wanted{$id}, $ip, $tls);
			$discovery->publish($id, $r->name, $r->port);
			$players{$id} = $r;
		}
		1;
	};
	$error = $ok ? undef : 'PLUGIN_TIDAL_CONNECT_NETWORK_ERROR';
}

sub usable {
	return Slim::Utils::PluginManager->isEnabled('Plugins::TIDAL::Plugin') && Plugins::TIDAL::API->can('getFormat')
		&& Plugins::TIDAL::API::getFormat() && keys %{ preferences('plugin.tidal')->get('accounts') || {} };
}

sub enabled { $prefs->client($_[0])->get('enabled') // 1 }
sub prefsDir { Slim::Utils::Prefs::dir() || scalar Slim::Utils::OSDetect::dirsFor('prefs') }
sub hasCertificate { -f File::Spec->catfile(prefsDir(), 'tidalconnect-device.pem') }
sub status { $error || (!$tls ? 'PLUGIN_TIDAL_CONNECT_NO_PEM' : %players ? 'PLUGIN_TIDAL_CONNECT_READY' : 'PLUGIN_TIDAL_CONNECT_IDLE') }

sub _stopAll { _stop($_) for keys %players; $discovery = $address = undef }
sub _stop {
	my ($id) = @_;
	$discovery->withdraw($id);
	(delete $players{$id})->stop;
}

1;
