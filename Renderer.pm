package Plugins::TIDALConnect::Renderer;

# One nonblocking TLS/WebSocket listener per published LMS player. All I/O,
# including the TLS handshake, runs on the event loop already used by LMS.
use strict;
use AnyEvent;
use AnyEvent::Socket qw(tcp_server);
use AnyEvent::Handle;
use Protocol::WebSocket::Handshake::Server;
use Protocol::WebSocket::Frame;
use JSON::PP qw(encode_json decode_json);
use Scalar::Util qw(weaken);
use Plugins::TIDALConnect::Session;

use constant MAX_FRAME => 262144;

sub new {
	my ($class, $client, $addr, $tls) = @_;
	my $self = bless { name => $client->name }, $class;
	my $weak = $self; weaken($weak);
	$self->{session} = Plugins::TIDALConnect::Session->new($client, sub {
		$weak->_frame('text', encode_json($_[0])) if $weak;
	});
	$self->{listener} = tcp_server $addr, 0, sub {
		$weak->_accept($_[0], $tls) if $weak && !$weak->{peer};
	}, sub { $self->{port} = $_[2]; return 8 };
	return $self;
}

sub port { $_[0]->{port} }
sub name { $_[0]->{name} }

sub stop {
	my ($self) = @_;
	delete $self->{listener};
	$self->_disconnect;
}

sub _accept {
	my ($self, $fh, $tls) = @_;
	$self->{hs} = Protocol::WebSocket::Handshake::Server->new;
	$self->{frames} = Protocol::WebSocket::Frame->new(max_payload_size => MAX_FRAME, max_fragments_amount => 8);
	my $weak = $self; weaken($weak);
	$self->{peer} = AnyEvent::Handle->new(fh => $fh, tls => 'accept', tls_ctx => $tls,
		rbuf_max => MAX_FRAME + 16384, rtimeout => 75,
		on_error => sub { $weak->_disconnect if $weak }, on_eof => sub { $weak->_disconnect if $weak },
		on_read => sub {
			return unless $weak;
			eval { $weak->_read(delete $_[0]->{rbuf}); 1 } or $weak->_disconnect;
		},
	);
	$self->{deadline} = AE::timer 12, 0, sub { $weak->_disconnect if $weak && !$weak->{session}->joined };
}

sub _read {
	my ($self, $data) = @_;
	if (my $hs = $self->{hs}) {
		$hs->parse($data) or die 'bad upgrade';
		return unless $hs->is_done;
		my $origin = $hs->req->origin;
		my $host = $hs->req->host;
		die 'bad upgrade' unless $hs->version eq 'draft-ietf-hybi-17' && (!$origin || $origin eq "https://$host" || $origin eq "http://$host");
		$self->{peer}->push_write($hs->to_string);
		delete $self->{hs};
		my $weak = $self; weaken($weak);
		$self->{ping} = AE::timer 25, 25, sub { $weak->_frame('ping', '') if $weak };
		$self->{status} = AE::timer 1, 1, sub {
			return unless $weak && $weak->{session}->joined;
			eval { $weak->{session}->report; 1 } or $weak->_disconnect;
		};
	}
	my $frames = $self->{frames};
	$frames->append($data);
	while (defined(my $bytes = $frames->next_bytes)) {
		die 'invalid client frame' unless $frames->masked && length($bytes) <= MAX_FRAME;
		return $self->_disconnect if $frames->is_close;
		if ($frames->is_ping) { $self->_frame('pong', $bytes); next }
		next if $frames->is_pong;
		die 'not text' unless $frames->is_text;
		my $p = decode_json($bytes);
		die 'not a command' unless ref($p) eq 'HASH';
		if (!$self->{session}->receive($p)) {
			$self->_frame('close', pack('n', 1000));
			if (my $h = $self->{peer}) {
				$h->on_read(sub { delete $_[0]->{rbuf} });
				$h->push_shutdown;
			}
			return;
		}
		return unless $self->{peer};
	}
}

sub _frame {
	my ($self, $type, $bytes) = @_;
	my $h = $self->{peer} or return;
	return $self->_disconnect if length($h->{wbuf} || '') + length($h->{_tls_wbuf} || '') > MAX_FRAME;
	$h->push_write(Protocol::WebSocket::Frame->new(type => $type, buffer => $bytes, max_payload_size => MAX_FRAME)->to_bytes);
}

sub _disconnect {
	my ($self) = @_;
	delete @$self{qw(deadline ping status hs frames)};
	$self->{session}->disconnected;
	my $h = delete $self->{peer};
	$h->destroy if $h;
}

1;
