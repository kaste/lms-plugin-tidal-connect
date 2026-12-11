package Plugins::TIDALConnect::Session;

use strict;
use JSON::PP ();
use Net::SSLeay;
use Plugins::TIDALConnect::Queue;

sub new {
	my ($class, $client, $send) = @_;
	return bless { client => $client, send => $send, serial => 0 }, $class;
}

sub receive {
	my ($self, $p) = @_;
	my $cmd = $p->{command} || '';
	if (!$self->{joined}) {
		if ($cmd eq 'startSession' && ($p->{appId} || '') eq 'tidal' && $p->{sessionCredential}) {
			delete @$self{qw(items startMs pending)};
			my $random = ''; Net::SSLeay::RAND_bytes($random, 16) == 1 or die 'no session entropy';
			$self->{id} = unpack('H*', $random);
			$self->_send('notifySessionStarted', sessionId => $self->{id}, joined => JSON::PP::false);
		}
		elsif ($cmd eq 'resumeSession' && $self->{id} && ($p->{sessionId} || '') eq $self->{id}) {
			$self->_send('notifySessionResumed', sessionId => $self->{id});
		}
		else {
			$self->_send('notifySessionError', requestedCommand => $cmd, errorCode => 1102);
			return 0;
		}
		$self->{joined} = 1;
		$self->report(1);
	}
	elsif ($cmd eq 'endSession') {
		if (($p->{sessionId} || '') ne $self->{id}) {
			$self->_send('notifySessionError', requestedCommand => $cmd, errorCode => 1102);
		} else {
			my $stop = $p->{stopCasting};
			$self->{client}->execute(['stop']) if $stop && defined $self->_index;
			$self->_send('notifySessionEnded', sessionId => $self->{id}, suspended => $stop ? JSON::PP::false : JSON::PP::true);
			delete @$self{qw(id items startMs)} if $stop;
		}
		$self->disconnected;
		return 0;
	}
	else {
		eval { $self->_command($cmd, $p); 1 } or $self->_result($p->{requestId}, 1002);
	}
	return 1;
}

sub joined { $_[0]->{joined} }
sub disconnected { delete @{$_[0]}{qw(joined pending)} }

sub _command {
	my ($self, $cmd, $p) = @_;
	my $client = $self->{client};
	if ($cmd =~ /\Aload(?:LocalQueue|CloudQueue|Media)\z/) {
		my $w = Plugins::TIDALConnect::Queue->new($p, ++$self->{serial});
		$self->_result($self->{pending}{request}, 1002) if $self->{pending};
		$self->{pending} = $w;
		if ($cmd eq 'loadLocalQueue') {
			$self->_send('requestQueueItems', queueRequestId => $w->{serial}, queueId => $w->{info}{queueId},
				itemId => $w->{current}{itemId}, beforeSize => $w->{info}{maxBeforeSize}, afterSize => $w->{info}{maxAfterSize});
		} elsif ($cmd eq 'loadCloudQueue') {
			$w->fetch($p->{queueServerInfo}, sub { $self->_loaded($w, $_[0]) });
		} else {
			$self->_loaded($w, [$w->{current}]);
		}
		return;
	}
	if ($cmd eq 'respondQueueItems') {
		my $w = $self->{pending};
		die 'stale' unless $w && defined $p->{queueRequestId} && $p->{queueRequestId} eq $w->{serial};
		die 'invalid window' unless $self->_loaded($w, $p->{mediaInfos});
	}
	elsif ($cmd eq 'setVolume') {
		my $level = $p->{level};
		die 'volume' unless defined($level) && $level =~ /\A(?:0(?:\.[0-9]+)?|1(?:\.0+)?)\z/;
		$client->execute(['mixer', 'volume', int(100 * $level + 0.5)]);
	}
	elsif ($cmd eq 'setMute') { $client->execute(['mixer', 'muting', $p->{mute} ? 1 : 0]) }
	else {
		my $index = $self->_index;
		die 'not our playlist' unless defined $index;
		if ($cmd eq 'pause') { $client->execute(['pause', 1]) }
		elsif ($cmd eq 'stop') { $client->execute(['stop']); delete $self->{startMs} }
		elsif ($cmd eq 'play') {
			$client->execute(['play']);
			my $ms = delete $self->{startMs};
			$client->execute(['time', $ms / 1000]) if $ms;
		} elsif ($cmd eq 'seek') {
			my $ms = Plugins::TIDALConnect::Queue::position($p->{position});
			if (defined $self->{startMs}) { $self->{startMs} = $ms }
			else { $client->execute(['time', $ms / 1000]) }
		} else {
			my $i = $cmd eq 'next' ? $index + 1 : $cmd eq 'previous' ? $index - 1 : $cmd eq 'selectQueueItem'
				? Plugins::TIDALConnect::Queue::indexOf($self->{items}, $p->{mediaInfo}{itemId}) : undef;
			die 'outside window' unless defined($i) && $i >= 0 && $i < @{$self->{items}};
			$client->execute(['playlist', 'index', $i]);
			delete $self->{startMs};
		}
	}
	$self->_result($p->{requestId}, 0);
	$self->report;
}

sub _loaded {
	my ($self, $w, $rows) = @_;
	# A response may arrive after a disconnect, new queue, or certificate change.
	return unless $self->{joined} && $self->{pending} && $self->{pending} == $w;
	delete $self->{pending};
	my $ok = eval {
		my ($items, $index) = $w->playlist($rows);
		my $max = Slim::Utils::Prefs::preferences('server')->get('maxPlaylistLength');
		die 'queue full' if $max && @$items > $max;
		my $format = Plugins::TIDAL::API::getFormat() or die 'TIDAL unavailable';
		my @urls = map { "tidal://$_->{mediaId}.$format" } @$items;
		my $ms = $w->{ms};
		for my $command (['playlist', 'clear'], ['playlist', 'shuffle', 0], ['playlist', 'repeat', $w->{repeat}],
			['playlist', 'addtracks', 'listref', \@urls],
			['playlist', 'index', $index, 0, !$w->{play}, $ms ? { timeOffset => $ms / 1000 } : undef]) {
			$self->{client}->execute($command)->isStatusDone or die 'load failed';
		}
		$self->{items} = $items;
		$self->{startMs} = $w->{play} ? undef : $ms;
		$self->_send('notifyQueueChanged', queueInfo => $w->{info});
		$self->report(1);
		1;
	};
	$self->_result($w->{request}, $ok ? 0 : 1002);
	return $ok;
}

sub report {
	my ($self, $force) = @_;
	my $c = $self->{client};
	my $vol = Slim::Utils::Prefs::preferences('server')->client($c)->get('volume') || 0;
	if ($force || $vol != ($self->{volume} // -101)) {
		$self->_send('notifyDeviceStatusChanged', volume => { level => $vol < 0 ? 0 : $vol / 100, mute => $vol < 0 ? JSON::PP::true : JSON::PP::false });
		$self->{volume} = $vol;
	}
	my ($state, $progress, $duration) = ('IDLE', 0, 0);
	my $i = $self->_index;
	if (defined $i) {
		$self->_send('notifyMediaChanged', mediaInfo => $self->{items}[$i]) if $force || $i != ($self->{index} // -1);
		my $mode = Slim::Player::Source::playmode($c) || 'stop';
		delete $self->{startMs} if $mode eq 'play';
		$state = $mode eq 'play' ? 'PLAYING' : $mode eq 'pause' || defined $self->{startMs} ? 'PAUSED' : 'IDLE';
		$progress = $self->{startMs} // int(1000 * (Slim::Player::Source::songTime($c) || 0));
		$duration = int(1000 * ($c->controller->playingSongDuration || 0));
	}
	$self->{index} = $i;
	my $status = "$state/$progress/$duration";
	if ($force || $status ne ($self->{status} || '')) {
		$self->_send('notifyPlayerStatusChanged', playerState => $state, progress => $progress, duration => $duration);
		$self->{status} = $status;
	}
}

sub _index {
	my ($self) = @_;
	my $items = $self->{items} or return;
	my $c = $self->{client};
	return unless @$items == Slim::Player::Playlist::count($c);
	my $i = Slim::Player::Source::playingSongIndex($c) // 0;
	return unless $i >= 0 && $items->[$i];
	my ($id) = (Slim::Player::Playlist::url($c, $i) || '') =~ m{\Atidal://([0-9]+)\.\w+\z};
	return defined($id) && $id eq $items->[$i]{mediaId} ? $i : undef;
}

sub _result {
	my ($self, $id, $code) = @_;
	$self->_send('notifyRequestResult', requestId => 0 + $id, resultCode => $code) if defined $id && $id =~ /\A[0-9]{1,10}\z/;
}

sub _send { my ($self, $cmd, %args) = @_; $self->{send}->({ command => $cmd, %args }) }

1;
