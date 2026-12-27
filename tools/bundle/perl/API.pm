# ExifTool calls four functions of Windows through the module Win32::API. This one, by dn, knows no others.
# See dnr_perl.c.
package Win32::API;
use strict;

our $VERSION = '0.84';

sub new {
    my ($class, $library, $name) = @_;
    return DNR::can_call($name) ? bless { name => $name }, $class : undef;
}

# what is given is changed in place
sub Call {
    my $self = shift;
    return DNR::call($$self{name}, @_);
}

1;
