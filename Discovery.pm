package Plugins::TIDALConnect::Discovery;

# One IPv4 DNS-SD responder for all local players. Instance and host names
# are stable ids; only the TXT friendly name changes when a player is renamed.
use strict;
use AnyEvent;
use AnyEvent::DNS;
use Digest::MD5 qw(md5_hex);
use Encode qw(encode_utf8);
use IO::Socket::INET;
use Scalar::Util qw(weaken);
use Socket qw(IPPROTO_IP IP_ADD_MEMBERSHIP IP_MULTICAST_IF IP_MULTICAST_TTL inet_aton sockaddr_in);

use constant SERVICE => '_tidalconnect._tcp.local';
use constant GROUP => '224.0.0.251';

sub new {
	my ($class, $addr) = @_;
	my $ip = inet_aton($addr) or die 'no LAN IPv4 address';
	my $sock = IO::Socket::INET->new(Proto => 'udp', LocalAddr => '0.0.0.0', LocalPort => 5353,
		ReuseAddr => 1, (eval { Socket::SO_REUSEPORT() } ? (ReusePort => 1) : ()), Blocking => 0) or die 'cannot bind mDNS';
	setsockopt($sock, IPPROTO_IP, IP_ADD_MEMBERSHIP, inet_aton(GROUP) . $ip) or die 'cannot join mDNS';
	setsockopt($sock, IPPROTO_IP, IP_MULTICAST_IF, $ip) or die 'cannot select mDNS interface';
	setsockopt($sock, IPPROTO_IP, IP_MULTICAST_TTL, pack('I', 255)) or die 'cannot set mDNS TTL';
	my $self = bless { sock => $sock, ip => $ip, dest => scalar sockaddr_in(5353, inet_aton(GROUP)), entries => {} }, $class;
	my $weak = $self; weaken($weak);
	$self->{read} = AE::io $sock, 0, sub { $weak->_read if $weak };
	return $self;
}

sub publish {
	my ($self, $id, $name, $port) = @_;
	my $hash = md5_hex(lc $id);
	my $instance = "LMS-$hash." . SERVICE;
	my $host = "lms-$hash.local";
	$name = substr(encode_utf8($name), 0, 248);
	my $txt = join '', map { pack 'C/a*', $_ } ("id=$hash", 'mn=LMS', "fn=$name", 'ca=0', 've=1');
	my $rows = $self->{entries}{$id} = [
		[SERVICE, 12, 1, _name($instance)],
		[$instance, 33, 0x8001, pack('nnn', 0, 0, $port) . _name($host)],
		[$instance, 16, 0x8001, $txt],
		[$host, 1, 0x8001, $self->{ip}],
	];
	$self->_reply($rows, 120);
}

sub withdraw {
	my ($self, $id) = @_;
	my $rows = delete $self->{entries}{$id} or return;
	$self->_reply($rows, 0);
}

sub _read {
	my ($self) = @_;
	my $from = recv($self->{sock}, my $packet, 9000, 0) or return;
	return if length($packet) < 12;
	my ($id, $flags, $count) = unpack 'nnn', $packet;
	return if $flags & 0xf800 || !$count || $count > 32;
	# Only decode the bounded question section; answers are not needed to
	# identify our instances. The LMS DNS decoder understands compressed names.
	substr($packet, 6, 6, "\0" x 6);
	my $query = eval { AnyEvent::DNS::dns_unpack($packet) } or return;
	my ($port) = sockaddr_in($from);
	for my $rows (values %{$self->{entries}}) {
		for my $q (@{$query->{qd}}) {
			my ($name, $type, $class) = @$q;
			next unless defined $name && defined $class && ($class eq 'in' || $class eq '32769');
			next unless grep { lc($_->[0]) eq lc($name) && ($type eq '*' || $AnyEvent::DNS::type_id{$type} == $_->[1]) } @$rows;
			my $legacy = $port != 5353;
			$self->_reply($rows, $legacy ? 10 : 120, ($legacy || $class eq '32769') ? $from : undef,
				$legacy ? $id : 0, $legacy ? _name($name) . pack('nn', $AnyEvent::DNS::type_id{$type}, 1) : '');
			last;
		}
	}
}

sub _reply {
	my ($self, $rows, $ttl, $dest, $xid, $question) = @_;
	my $msg = pack('n6', $xid || 0, 0x8400, $question ? 1 : 0, scalar @$rows, 0, 0) . ($question || '');
	for my $row (@$rows) {
		my ($name, $type, $class, $data) = @$row;
		$msg .= _name($name) . pack('nnNn', $type, $question ? 1 : $class, $ttl, length $data) . $data;
	}
	send($self->{sock}, $msg, 0, $dest || $self->{dest});
}

sub _name { pack('(C/a*)*', split(/\./, $_[0]), '') }

1;
