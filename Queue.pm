package Plugins::TIDALConnect::Queue;

use strict;
use JSON::PP qw(decode_json);
use URI;

sub new {
	my ($class, $p, $serial) = @_;
	my $current = _track($p->{currentMediaInfo} || $p->{mediaInfo});
	my $info = $p->{queueInfo} || {};
	my $mode = $info->{repeatMode} || 'OFF';
	my $repeat = { OFF => 0, ONE => 1, ALL => 2 }->{$mode} // die 'repeat';
	return bless { current => $current, serial => $serial, request => $p->{requestId},
		ms => position($p->{position} // 0), play => !!$p->{autoplay}, repeat => $repeat,
		info => { queueId => $info->{queueId} // '', repeatMode => $mode,
			shuffled => $info->{shuffled} ? JSON::PP::true : JSON::PP::false,
			map { my $n = $info->{$_} // 20; $_ => $n =~ /\A[0-9]{1,2}\z/ && $n <= 20 ? 0 + $n : 20 }
			qw(maxBeforeSize maxAfterSize) },
	}, $class;
}

sub playlist {
	my ($self, $rows) = @_;
	die 'window size' unless ref($rows) eq 'ARRAY' && @$rows && @$rows <= 41;
	my @items = map { _track($_) } @$rows;
	my $index = indexOf(\@items, $self->{current}{itemId});
	die 'current item missing' unless defined $index;
	return (\@items, $index);
}

sub fetch {
	my ($self, $server, $done) = @_;
	# Only the queue endpoint is fetched. Never follow a redirect with the
	# phone's credential, or fetch a media URL supplied by a controller.
	my $base = $server->{serverUrl} || '';
	my $qid = $self->{info}{queueId};
	die 'unknown queue server' unless $base =~ m{\Ahttps://(?:[a-z0-9-]+\.)+tidal(?:hifi)?\.com(?::443)?(?:/[a-z0-9_./-]*)?\z}i
		&& $qid =~ /\A[a-zA-Z0-9_-]{1,128}\z/;
	$base =~ s{/$}{};
	my $url = URI->new("$base/$qid/window");
	$url->query_form(itemid => $self->{current}{itemId}, beforesize => $self->{info}{maxBeforeSize}, aftersize => $self->{info}{maxAfterSize});
	my $auth = $server->{authInfo} || {};
	my $token = $auth->{headerAuth};
	if (!$token && (my $bearer = $auth->{oauthServerInfo}{authInfo}{oauthParameters}{accessToken})) { $token = "Bearer $bearer" }
	my %headers;
	$headers{Authorization} = $token if defined $token && $token =~ /\A[\x20-\x7e]+\z/;
	for (@{$server->{httpHeaderFields} || []}) { $headers{$1} = $2 if /\A(X-Tidal-[A-Z0-9-]+): *([\x20-\x7e]*)\z/i }
	require Slim::Networking::SimpleAsyncHTTP;
	die 'HTTPS unavailable' unless Slim::Networking::SimpleAsyncHTTP::hasSSL();
	Slim::Networking::SimpleAsyncHTTP->new(sub {
		my ($http) = @_;
		my $rows = eval {
			die 'response' unless $http->code == 200 && length($http->content) <= 1024 * 1024;
			my $items = decode_json($http->content)->{items};
			die 'items' unless ref($items) eq 'ARRAY' && @$items <= 41;
			[ map { my $d = $_->{display_info} || {}; +{ itemId => $_->{id}, mediaId => $_->{media_id},
				mediaType => (($_->{type} || '') eq 'video' ? 1 : 0), metadata => { title => $d->{title},
				artists => $d->{artists}, albumTitle => $d->{album_title}, duration => $d->{duration_ms} } } } @$items ];
		};
		$done->($rows);
	}, sub { $done->(undef) }, { timeout => 8, maxRedirect => 0,
		options => { SSL_verify_mode => 1, SSL_verifycn_scheme => 'http' } })->get("$url", %headers);
}

sub indexOf {
	my ($items, $id) = @_;
	return unless defined $id;
	for my $i (0 .. $#$items) { return $i if $items->[$i]{itemId} eq $id }
	return;
}

sub position { die 'position' unless defined $_[0] && $_[0] =~ /\A[0-9]{1,9}(?:\.\d+)?\z/; return int($_[0]) }

sub _track {
	my ($m) = @_;
	die 'track' unless ref($m) eq 'HASH' && !$m->{mediaType} && ($m->{mediaId} // '') =~ /\A[0-9]{1,20}\z/;
	return { mediaId => "$m->{mediaId}", itemId => $m->{itemId} // "$m->{mediaId}", mediaType => 0, metadata => $m->{metadata} || {} };
}

1;
