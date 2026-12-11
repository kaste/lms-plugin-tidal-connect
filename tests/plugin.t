use strict;
use warnings;
use Test::More;
use FindBin;
use lib $FindBin::Bin;
use PluginLib;
use Plugins::TIDALConnect::Session;
use Plugins::TIDALConnect::Discovery;
use Socket qw(inet_aton);

{ package Slim::Utils::Prefs; sub preferences { bless {}, __PACKAGE__ } sub client { shift } sub get { $_[1] eq 'volume' ? 45 : 0 }
  package Slim::Player::Source; sub playingSongIndex { 0 } sub playmode { 'play' } sub songTime { 3 }
  package Slim::Player::Playlist; our @urls; sub count { scalar @urls } sub url { $urls[$_[1]] }
  package Plugins::TIDAL::API; sub getFormat { 'flc' }
  package Player; sub name { 'Kitchen' } sub controller { shift } sub playingSongDuration { 100 }
  sub execute { push @{$_[0]{cmd}}, $_[1]; @Slim::Player::Playlist::urls = @{$_[1][3]} if $_[1][1] && $_[1][1] eq 'addtracks'; return $_[0] }
  sub isStatusDone { 1 }
}
my $client = bless { cmd => [] }, 'Player';
my @sent;
my $s = Plugins::TIDALConnect::Session->new($client, sub { push @sent, $_[0] });
ok !$s->receive({command=>'play'}), 'reject controls before session';
is $sent[-1]{command}, 'notifySessionError';
ok $s->receive({command=>'startSession',appId=>'tidal',sessionCredential=>'test'}), 'join session';
my @items = ({itemId=>'one',mediaId=>'12'},{itemId=>'two',mediaId=>'12'});
$s->receive({command=>'loadLocalQueue', queueInfo=>{queueId=>'Q'}, currentMediaInfo=>$items[1], position=>3000, autoplay=>1, requestId=>7});
is $sent[-1]{command}, 'requestQueueItems';
my $seq = $sent[-1]{queueRequestId};
$s->receive({command=>'respondQueueItems', queueRequestId=>$seq+1, mediaInfos=>\@items, requestId=>8});
is $sent[-1]{resultCode}, 1002, 'reject stale window';
$s->receive({command=>'respondQueueItems', queueRequestId=>$seq, mediaInfos=>\@items, requestId=>9});
is_deeply \@Slim::Player::Playlist::urls, ['tidal://12.flc','tidal://12.flc'], 'stream via TIDAL plugin';
is_deeply $client->{cmd}[-1], ['playlist','index',1,0,'',{timeOffset=>3}], 'select item identity, not first matching track';
ok +(grep { $_->{command} eq 'notifyRequestResult' && $_->{requestId} == 7 && !$_->{resultCode} } @sent), 'original load acknowledged';
$s->receive({command=>'pause'});
is_deeply $client->{cmd}[-1], ['pause',1];
my $n = @{$client->{cmd}};
$s->receive({command=>'loadMedia', mediaInfo=>{mediaId=>'file:///invalid'}, requestId=>10});
is $sent[-1]{resultCode}, 1002;
@Slim::Player::Playlist::urls = ('file:///other.flac');
$s->receive({command=>'stop',requestId=>11});
is scalar @{$client->{cmd}}, $n, 'do not stop another playlist';
$s->disconnected;
ok !$s->joined, 'controls require a fresh connection handshake';

{ package Records; our @ISA=('Plugins::TIDALConnect::Discovery'); sub _reply { $_[0]{last} = [@_[1,2]] } }
my $d = bless { ip => inet_aton('127.0.0.1') }, 'Records';
$d->publish('aa:bb','Kitchen',7654);
my ($records, $ttl) = @{$d->{last}};
is_deeply [map { $_->[1] } @$records], [12,33,16,1], 'DNS-SD record types';
my (undef,undef,$port) = unpack 'nnn', $records->[1][3];
is $port, 7654, 'SRV points to actual receiver port';
ok grep($_ eq 'fn=Kitchen', unpack('(C/a*)*', $records->[2][3])), 'friendly name in TXT';
$d->withdraw('aa:bb'); is $d->{last}[1], 0, 'send goodbye on withdrawal';
done_testing;
