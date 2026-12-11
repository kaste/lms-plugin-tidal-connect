package Plugins::TIDALConnect::Settings;

use strict;
use base qw(Slim::Web::Settings);
use Slim::Utils::Prefs;
use Slim::Utils::Log;
use Slim::Utils::Strings qw(string);

sub name { Slim::Web::HTTP::CSRF->protectName('PLUGIN_TIDAL_CONNECT') }
sub page { Slim::Web::HTTP::CSRF->protectURI('plugins/TIDALConnect/settings/basic.html') }

sub handler {
	my ($class, $client, $params) = @_;
	my $prefs = preferences('plugin.tidalconnect');
	my @players = sort { lc($a->name) cmp lc($b->name) } grep { $_->connected } Slim::Player::Client::clients();
	# LMS itself logs raw request bodies when network.http debug is on.
	$params->{httpDebug} = main::DEBUGLOG && logger('network.http')->is_debug;
	my $pem = delete $params->{devicePem};
	if ($params->{saveSettings}) {
		my $ok = eval {
			if (defined $pem && length $pem) {
				die 'invalid import' if $params->{httpDebug} || $params->{removePem} || !$params->{content};
				Plugins::TIDALConnect::Plugin::installCertificate($pem);
			} elsif ($params->{removePem}) {
				Plugins::TIDALConnect::Plugin::removeCertificate();
			}
			for my $player (@players) {
				$prefs->client($player)->set('enabled', $params->{'enabled_' . $player->id} ? 1 : 0);
			}
			Plugins::TIDALConnect::Plugin::syncPlayers();
			1;
		};
		$params->{warning} = string('PLUGIN_TIDAL_CONNECT_SAVE_ERROR') unless $ok;
	}
	delete @$params{qw(content url_query)} if defined $pem;
	$params->{usable} = Plugins::TIDALConnect::Plugin::usable();
	$params->{hasPem} = Plugins::TIDALConnect::Plugin::hasCertificate();
	$params->{receiverStatus} = Plugins::TIDALConnect::Plugin::status();
	$params->{players} = [ map { {
		id => $_->id, name => $_->name, enabled => Plugins::TIDALConnect::Plugin::enabled($_),
	} } @players ];
	return $class->SUPER::handler($client, $params);
}

1;
