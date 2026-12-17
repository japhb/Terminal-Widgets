# ABSTRACT: Wrapper of Terminal::Print::Widget with EventHandling and Animation hooks

use nano;
use Text::MiscUtils::Layout;

use Terminal::Print::Widget;
use Terminal::Print::Animated;
use Terminal::Print::BoxDrawing;

use Terminal::Widgets::Common;
use Terminal::Widgets::WidgetRegistry;
use Terminal::Widgets::Events;
use Terminal::Widgets::DirtyAreas;
use Terminal::Widgets::Layout;
use Terminal::Widgets::Themable;


#| Wrapper of Terminal::Print::FrameInfo
class Terminal::Widgets::FrameInfo is Terminal::Print::FrameInfo { }


#| Extension to Terminal::Print::Widget, Animated and with EventHandling
class Terminal::Widgets::Widget
   is Terminal::Print::Widget
 does Terminal::Print::Animated
 does Terminal::Print::BoxDrawing
 does Terminal::Widgets::Common
 does Terminal::Widgets::WidgetRegistry
 does Terminal::Widgets::Events::EventHandling
 does Terminal::Widgets::DirtyAreas
 does Terminal::Widgets::Themable {
    #| Dynamic layout node associated with this widget
    has Terminal::Widgets::Layout::Dynamic $.layout;

    has Str:D $.id = ''; #= String ID (must be unique within TopLevel *if* non-empty)
    has Int:D $.z  = 0;  #= Z offset from parent; default = in-plane

    has Int $.x-offset;  #= Cumulative X offset from screen root, + = right
    has Int $.y-offset;  #= Cumulative Y offset from screen root, + = down
    has Int $.z-offset;  #= Cumulative Z offset from screen root, + = nearer

    has %!color-cache = '' => '',;  #= Cache of color string -> SGR code conversion
    has $!Cell = self.grid.cell('', '').WHAT;  #= Type object for grid cell class


    submethod TWEAK() {
        self.init-themable;
    }

    #| OVERRIDE IN SUBCLASSES: Set the layout-class for this Widget type
    method layout-class() { Terminal::Widgets::Layout::Widget }

    #| Register a Widget subclass for Layout and Simple::TopLevel
    method register() {
        my $moniker      = self.gist-name;
        my $widget-class = self.WHAT;
        my $layout-class = self.layout-class;
        my $builder-name = $layout-class.builder-name;

        self.register-widget(:$moniker, :$builder-name,
                             :$widget-class, :$layout-class);
    }

    #| gist that improves readability and doesn't pull in widget backing grid
    method gist() {
        my @flags = self.gist-flags.grep(?*);
        my $dirty = self.gist-dirty-areas;

        # Defang possibly undefined values
        my sub d($v) { $v // '*' }

        self.gist-name ~ '|' ~ @flags.join(',')
        ~ ' w:' ~ d($.w) ~ ',h:' ~ d($.h)
        ~ ' x:' ~ d($.x) ~ ',y:' ~ d($.y) ~ ',z:' ~ d($.z)
        ~ ' xo:' ~ d($.x-offset) ~ ',yo:' ~ d($.y-offset) ~ ',zo:' ~ d($.z-offset)
        ~ ' dirty:' ~ $dirty
    }

    #| General widget gist flags
    method gist-flags() {
        my $is-toplevel = self.toplevel === self;

        ('id:' ~ $.id.raku if $.id),
        ((self.is-current-toplevel ?? 'CURRENT-TOPLEVEL' !! 'is-toplevel') if $is-toplevel),
        ('enabled' if $!enabled),
    }

    #| Wrap an existing T::P::Grid into a T::W::Widget with proper layout
    #| styling information and proper linkups to widget and layout trees
    method new-from-grid($grid, |c) {
        callsame.fix-layout
    }

    #| Fix the current layout of the widget by computing a fixed Layout from
    #| the widget's current attributes, and then setting the widget's current
    #| layout to that newly computed fixed Layout object
    method fix-layout() {
        self.set-layout(self.as-fixed-layout)
    }

    #| Create a fixed Layout object based on current Widget details, which may
    #| have been computed dynamically or specified manually
    method as-fixed-layout() {
        my $parent    = $.parent.?layout;
        my $requested = Terminal::Widgets::Layout::Style.new(set-w => $.w,
                                                             set-h => $.h);
        # XXXX: What about widgets with children?  Decide dynamically or always
        #       go with Leaf or Widget respectively?
        my $layout    = Terminal::Widgets::Layout::Leaf.new(:$requested, :$parent,
                                                            :$.x, :$.y);

        # NOTE: Intentionally ignoring Failure possibility, because the above
        #       creation of $requested and $layout cannot fail -- a Style with
        #       only set-w/h defined will auto-fill its other attributes in a
        #       way that always makes sense, and initial-compute on a Style
        #       auto-filled in this way trivially does nothing but make an
        #       identical Style clone.
        $layout.compute-layout
    }

    #| Set this widget's layout attribute, and set that layout's widget
    #| attribute to this widget.  Used for bootstrapping, such as setting
    #| TopLevel's layout or building the layout for a widget created from
    #| an existing grid.
    method set-layout($!layout) { $!layout.widget = self }

    #| Non-TopLevel Widgets cannot be the terminal's current-toplevel
    method is-current-toplevel(--> False) { }

    #| Find the nearest ancestor (or self) that doesn't have a Widget parent,
    #| and thus should be the nearest 'toplevel' (without use'ing TopLevel)
    method toplevel() {
        my $toplevel = self;
        $toplevel .= parent while $toplevel.parent ~~ Terminal::Widgets::Widget;
        $toplevel
    }

    #| Determine the terminal connected to the toplevel of this widget
    method terminal() {
        self.toplevel.terminal
    }

    #| Determine default focus point within widget tree
    method default-focus() {
        if $.focused-child {
            $.focused-child.default-focus
        }
        else {
            my $focusable =  @.children.first(*.^can('process-input'))
                          || @.children.first(Terminal::Widgets::Events::EventHandling);
            $focusable ?? $focusable.default-focus() !! self
        }
    }

    #| Gain focus and ensure that proper child is focused
    method gain-focus(Bool:D :$redraw = True) {
        # note 'default-focus is ' ~ self.default-focus.gist-name;
        self.toplevel.focus-on(self.default-focus, :$redraw);
    }

    #| Find first matching widget in this subtree, starting with self
    method first-widget($matcher = { True }) {
        if self ~~ $matcher {
            self
        }
        else {
            for @.children {
                 .return with .first-widget($matcher);
            }
        }
    }

    #| Find last matching widget in this subtree, ending with self
    method last-widget($matcher = { True }) {
        for @.children.reverse {
            .return with .last-widget($matcher);
        }
        self ~~ $matcher ?? self !! Nil
    }

    #| Find next matching widget after self
    method next-widget($matcher = { True }) {
        if $.parent {
            # Check following siblings
            my $found-self = False;
            for $.parent.children {
                if $_ === self {
                    $found-self = True;
                }
                elsif $found-self {
                    .return with .first-widget($matcher);
                }
            }

            # No luck with siblings, go to cousins
            $.parent.next-widget($matcher)
        }
        else { Nil }
    }

    #| Find previous matching widget before self
    method prev-widget($matcher = { True }) {
        if $.parent {
            # Check leading siblings
            my $found-self = False;
            for $.parent.children.reverse {
                if $_ === self {
                    $found-self = True;
                }
                elsif $found-self {
                    .return with .last-widget($matcher);
                }
            }

            # No luck with siblings, go to cousins
            $.parent.prev-widget($matcher)
        }
        else { Nil }
    }

    #| Update computed upper-left coordinate offsets for self and children
    method recalc-coord-offsets(Int:D $parent-x, Int:D $parent-y, Int:D $parent-z) {
        # Recompute offsets for self
        $!x-offset = $.x + $parent-x;
        $!y-offset = $.y + $parent-y;
        $!z-offset = $.z + $parent-z;

        # Ask children to recompute their offsets
        .recalc-coord-offsets($!x-offset, $!y-offset, $!z-offset) for @.children;
    }

    #| After moving, call recalc-coord-offsets on self, and set dirty areas if needed
    method move-to($x, $y, $!z = $.z, Bool:D :$dirty = True) {
        my $old-x = $.x;
        my $old-y = $.y;
        callwith($x, $y);

        if $.parent {
            if $dirty && self.parent-dirtyable {
                # Dirty the before and after areas
                $.parent.add-dirty-rect($old-x, $old-y, $.w, $.h);
                $.parent.add-dirty-rect($x,     $y,     $.w, $.h);
            }

            self.recalc-coord-offsets($.parent.x-offset,
                                      $.parent.y-offset,
                                      $.parent.z-offset);
        }
        else {
            self.recalc-coord-offsets(0, 0, 0);
        }
    }

    #| Resize or move this widget
    method update-geometry( Int:D :$x = $.x,  Int:D :$y = $.y, Int:D :$z = $.z,
                           UInt:D :$w = $.w, UInt:D :$h = $.h) {
        my $pos-changed  = $x != $.x || $y != $.y || $z != $.z;
        my $size-changed = $w != $.w || $h != $.h;
        return unless $pos-changed || $size-changed;

        my $add-dirt = self.parent-dirtyable;
        $.parent.add-dirty-rect($.x, $.y, $.w, $.h) if $add-dirt;

        self.move-to($x, $y, $z, :!dirty) if $pos-changed;

        if $size-changed {
            # XXXX: Does not currently save old contents at all
            my $new-grid = $.grid.WHAT.new($w, $h);
            self.replace-grid($new-grid);
            self.set-all-dirty;
        }

        $.parent.add-dirty-rect($x, $y, $w, $h) if $add-dirt;
    }

    #| Compute the width of the content area (widget minus framing), min 0
    method content-width(--> UInt:D) {
        0 max $.w - $.layout.computed.width-correction
    }

    #| Compute the height of the content area (widget minus framing), min 0
    method content-height(--> UInt:D) {
        0 max $.h - $.layout.computed.height-correction
    }

    #| Compute the X, Y, W, H rect of the content area (widget minus framing);
    #| all values are returned as UInt:D (>= 0)
    method content-rect(Terminal::Widgets::Layout::Style:D $layout
                        = self.layout.computed) {
        (0 max $layout.left-correction,
         0 max $layout.top-correction,
         0 max $.w - $layout.width-correction,
         0 max $.h - $layout.height-correction)
    }

    #| Fully refresh this widget and optionally force a print
    method full-refresh(Bool:D :$print = True) {
        my $gist-name = self.gist-name;
        note '🆕 Starting full-refresh of: ' ~ $gist-name if $!debug;
        my $t0 = nano;

        self.clear-frame;
        self.draw-frame;
        self.composite(:$print);

        self.debug-elapsed($t0, desc => $gist-name ~ '.full-refresh');
    }

    #| Clear the frame and set it all-dirty (so it requires composite)
    method clear-frame() {
        $.grid.clear;
        self.set-all-dirty;
    }

    #| Composite children with painter's algorithm (in Z order, back to front)
    #| with framing (padding, border, margin) and then content drawn at Z = 0
    method draw-frame() {
        # If children exist, do full painter's algorithm
        if @.children {
            # XXXX: Clip children to content area?

            # XXXX: Cache the sorted order?  Needs careful invalidation handling.
            my %grouped = @.children.sort({ .?z // 0 }).classify({ (.?z // 0) > 0 });

            # Draw children behind framing/content
            for @(%grouped{False} // Empty) {
                .composite;

                # Assume children that don't understand the DirtyAreas protocol
                # are always completely dirty (DirtyAreas compositing adds dirty
                # areas as needed, but other children don't know to do so)
                self.add-dirty-rect(.x, .y, .w, .h)
                    unless $_ ~~ Terminal::Widgets::DirtyAreas;
            }

            # Draw framing, then content
            self.draw-framing;
            self.draw-content;

            # Draw children in front of framing/content
            for @(%grouped{True} // Empty) {
                .composite;

                # Assume children that don't understand the DirtyAreas protocol
                # are always completely dirty (DirtyAreas compositing adds dirty
                # areas as needed, but other children don't know to do so)
                self.add-dirty-rect(.x, .y, .w, .h)
                    unless $_ ~~ Terminal::Widgets::DirtyAreas;
            }
        }
        # If no children, just draw framing then content
        else {
            self.draw-framing;
            self.draw-content;
        }
    }

    #| Draw framing (padding, border, margin) for current widget
    method draw-framing() {
        # XXXX: Detect unchanged style and avoid extra work?
        # XXXX: What about dirty areas?
        my $style = self.layout.computed;
        if $style && $style.has-framing {
            # XXXX: Avoid explicitly drawing padding and/or margin if they
            #       have no color and have not been dirtied?
            # XXXX: Does not clear old framing elements
            self.draw-margin  if $style.has-margin;
            self.draw-border  if $style.has-border;
            self.draw-padding if $style.has-padding;
        }
    }

    #| Draw margin
    method draw-margin() {
    }

    #| Draw border
    method draw-border() {
        my $style = self.layout.computed;
        my $x1    = $style.ml;
        my $y1    = $style.mt;
        my $x2    = $.w - $style.mr - 1;
        my $y2    = $.h - $style.mb - 1;

        # Draw equal-width portion of border as efficiently as possible
        my $min = min $style.bt, $style.br, $style.bb, $style.bl;
        for ^$min {
            self.draw-box($x1, $y1, $x2, $y2, color => 'white');
            # XXXX: Support visually equal spacing: $x1 += 2; $x2 -= 2;
            # XXXX: Would need sizing support in BoxModel also ...
            ++$x1; --$x2;
            ++$y1; --$y2;
        }

        # XXXX: Draw remaining partial borders
        my $bt = $style.bt - $min;
        my $br = $style.br - $min;
        my $bb = $style.bb - $min;
        my $bl = $style.bl - $min;
    }

    #| Draw padding
    method draw-padding() {
    }

    #| Draw content in content area
    method draw-content() {
        # XXXX: Just a stub for now
    }

    #| Render spans on a single line, optimizing for monospace spans
    #
    #  NOTE: This is a core rendering routine in the span-centric drawing
    #        model and must optimize for performance.  Thus draw-line-spans
    #        assumes that the surrounding drawing code has validated its
    #        arguments BEFORE passing them in, rather than validating them
    #        anew on every single call.
    #
    #        It also optimizes drawing under the assumption that no characters
    #        to be drawn are 0-width. While 0-width is common for *codepoints*,
    #        it should not be true of *graphemes* that you intend to display.
    #        In particular, it will probably do the wrong thing with 0-width
    #        control characters embedded in the string, such as BiDi overrides.
    #
    method draw-line-spans(UInt:D $line-x is copy, UInt:D $line-y,
                           UInt:D $w, @line, UInt:D :$x-scroll = 0) {

        # This algorithm uses a lot of parameters and working variables;
        # here's a quick reference:
        #
        # grid              A pre-deconted reference to this Widget's backing Grid
        # @row              The Grid.grid row corresponding to $line-y
        # @line             Array of Spans to be drawn on this line
        # $_ (topic)        Current Span object within the @line array
        #
        # $line-x,$line-y   Current drawing coordinates on the backing grid
        # $w                Width in cells of visible drawable area
        # $x-scroll         Count of cells the drawing area is scrolled horizontally
        # $span-x           Count of Span cells processed *so far* during this call
        # $next             Cells expected processed *after* current Span is complete
        #
        # $char             Current character within current Span's text
        # $width            Width of current character
        # $c-next           Next $line-x after drawing the current character
        # sgr               SGR escape code representation of span's color
        # $cell             Colored cell to be drawn in grid for current character

        my \grid  := $.grid<>;
        my @row   := grid.grid.AT-POS($line-y)<> // return;
        my $span-x = 0;

        grid.with-grid-lock: {
            grid.reset-grid-string;

            for @line {
                use Terminal::ANSIColor; # lexical imports FTW

                my $next = $span-x + .width;
                if is-monospace-core(.text, +.wide-context) {
                    if $x-scroll <= $span-x && $next <= $x-scroll + $w  {
                        # Span fully visible and monospace; render entire span and
                        # move line-x the full width. This is the FASTEST span path.
                        my \sgr   = .color.contains(',')
                                     ?? color(.color)
                                     !! %!color-cache{.color} //= color(.color);
                        my @cells = sgr ?? .text.comb.map({ $!Cell.fast-create-sgr($_, sgr) })
                                        !! .text.comb;
                        @row.splice($line-x, @cells.elems, @cells);
                        $line-x += .width;
                    }
                    elsif $x-scroll < $next {
                        # Span partially visible and monospace; render visible
                        # substring and move line-x accordingly.  This is the
                        # MEDIUM speed path.
                        my $start   = 0 max $x-scroll - $span-x;
                        my $max-len = 0 max $w - (0 max $span-x - $x-scroll);
                        my $text    = substr(.text, $start, $max-len);

                        my \sgr   = .color.contains(',')
                                     ?? color(.color)
                                     !! %!color-cache{.color} //= color(.color);
                        my @cells = sgr ?? $text.comb.map({ $!Cell.fast-create-sgr($_, sgr) })
                                        !! $text.comb;
                        @row.splice($line-x, @cells.elems, @cells);
                        $line-x += $text.chars;
                    }
                    # else monospace span is not visible, so don't draw this span
                }
                elsif $x-scroll < $next {
                    # Span is duospaced and possibly visible, but may be cut off by
                    # x-scroll or width; need to render cell-by-cell.  This is a
                    # potentially SLOW path!

                    # XXXX: Currently leaves untouched split character cells;
                    #       should this overwrite with ' ' instead?

                    my int $wide-context = +.wide-context;
                    my \sgr   = .color.contains(',')
                                 ?? color(.color)
                                 !! %!color-cache{.color} //= color(.color);

                    for .text.comb -> $char {
                        my $width  = duospace-width-core($char, $wide-context);
                        my $c-next = $line-x + $width;

                        # Wide char cut off (split) by drawing area width, done
                        last if $c-next > $w;

                        if $x-scroll <= $span-x {
                            # Character fully visible; update optionally-colored
                            # first cell, empty second cell if character was wide,
                            # and move line-x forward by full character width.

                            my $cell = sgr ?? $!Cell.fast-create-sgr($char, sgr) !! $char;
                            @row.ASSIGN-POS($line-x, $cell);
                            @row.ASSIGN-POS($line-x + 1, '') if $width > 1;
                            $line-x = $c-next;
                        }
                        elsif $x-scroll == $span-x + 1 && $width == 2 {
                            # Wide char split by x-scroll, skip forward 1 cell
                            $line-x++;
                        }

                        $span-x += $width;
                    }
                }
                # else span has been scrolled past, so don't draw this span

                # Span complete, update span-x and check if any drawing width left
                last if ($span-x = $next) - $x-scroll >= $w;
            }

        }  # grid.with-grid-lock
    }

    #| Clip a rectangle to the content area of this widget
    method clip-to-content-area($dx is copy, $dy is copy, $w is copy, $h is copy,
                                $sx is copy = 0, $sy is copy = 0) {
        my $style = self.layout.computed;
        my $ct    = $style.top-correction;
        my $cl    = $style.left-correction;
        my $cr    = $.w - $style.right-correction;
        my $cb    = $.h - $style.bottom-correction;

        # Adjust for upper-left corner outside of content area:
        # * Move   DX,DY (dest-X,dest-Y) back into content area
        # * Adjust SX,SY (source-X,source-Y) to compensate
        # * Shrink W,H   (Width,Height) to compensate
        if $dx < $cl {
            my $xd = $cl - $dx;
            $w    -= $xd;
            $sx   += $xd;
            $dx    = $cl;
        }
        if $dy < $ct {
            my $yd = $ct - $dy;
            $h    -= $yd;
            $sy   += $yd;
            $dy    = $ct;
        }

        # If it's entirely outside the content area or the rectangle doesn't
        # have positive extent in both dimensions, clip to zero size
        if $dx >= $cr || $dy >= $cb || $w <= 0 || $h <= 0 {
            # Empty rect at (possibly adjusted) X,Y
            ($dx, $dy, 0, 0, $sx, $sy)
        }
        else {
            # Shrink the rectangle if it extends past the right or bottom edge
            # of the content area; return clipped but non-empty rect with
            # updated source location
            ($dx, $dy, ($w min $cr - $dx), ($h min $cb - $dy), $sx, $sy)
        }
    }

    #| Copy from a source grid to the content area of this widget, protected by
    #| this widget's grid lock (as per Terminal::Print::Grid rules).
    method copy-to-content-area($source, $srect = (0, 0, $source.w, $source.h)) {
        # NOTE: Micro-optimized a bit because it's on a very hot path

        # Clip to our content area and check that the result is non-empty
        my $clipped = self.clip-to-content-area($source.x + $srect[0],
                                                $source.y + $srect[1],
                                                $srect[2],  $srect[3],
                                                $srect[0],  $srect[1]);
        my ($dx, $dy, $w, $h, $sx, $sy) = @$clipped;
        return $clipped unless $w && $h;

        # Look through abstractions to true underlying grid arrays
        my $dg  = $.grid.grid;
        my $sg  = $source.grid;
           $sg .= grid if $sg ~~ Terminal::Print::Grid;

        # Actually do the copy, optimizing for full-source-width copies if possible
        if !$sx && $w == $source.w {
            # Fast path; whole source rows can be copied
            $.grid.with-grid-lock: {
                $dg.AT-POS($dy + $_).splice($dx, $w, $sg.AT-POS($sy + $_)) for ^$h;
            }
        }
        else {
            # General path
            my $sx2 = $sx + $w - 1;
            $.grid.with-grid-lock: {
                $dg.AT-POS($dy + $_).splice($dx, $w, $sg.AT-POS($sy + $_)[$sx..$sx2]) for ^$h;
            }
        }

        # Pass clipped coordinates back to callers to avoid recalculation
        $clipped
    }

    #| Copy from a source grid to the content area of this widget as with
    #| .copy-to-content-area, and then print the modified area, all while
    #| holding this widget's grid lock (as per Terminal::Print::Grid rules).
    method print-to-content-area($source, $srect = (0, 0, $source.w, $source.h)) {
        # NOTE: Micro-optimized a bit because it's on a very hot path
        $.grid.with-grid-lock: {
            my ($x1, $y1, $w, $h) = self.copy-to-content-area($source, $srect);
            my $x2 = $x1 + $w - 1;
            my $g  = $.grid;

            ($y1 .. ($y1 + $h - 1))
                .map({ $g.span-string($x1, $x2, $_) }).join.print
                if $w && $h;
        }
    }

    #| Return an optionally framed debug rendering of the current widget grid
    method debug-grid(Bool :$framed = True) {
        my $grid = $.grid.grid;
        my $vert = $framed ?? '│' !! '';

        ('┌' ~ '─' x $.w ~ '┐' ~ $?NL if $framed) ~
        $grid.map({ $vert ~ .join ~ $vert ~ $?NL }).join ~
        ('└' ~ '─' x $.w ~ '┘'        if $framed)
    }

    #| Union all dirty areas, update parent's dirty list if needed, and composite
    method composite(Bool:D :$print = False) {
        # Heuristic: If the parent is dirty, assume asked to re-composite fully
        #            to fix parent even if *this* widget has no dirty areas.
        my @dirty  := self.snapshot-dirty-areas;
        my @merged := self.parent-dirtyable && $.parent.is-dirty
                        ?? ((0, 0, $.w, $.h),)
                        !! self.merge-dirty-areas(@dirty);

        if $!debug >= 2 {
            note '-> Compositing ' ~ self.gist-name ~ ':';

            if $!debug >= 3 {
                note '   Merged dirty areas: ' ~ @merged.map(*.gist).join(' ');

                if $!debug >= 4 {
                    note '   Backtrace:';
                    note Backtrace.new.Str.subst(/' at ' \S+/, '', :g).indent(5);
                }
            }
        }

        if $.parent ~~ Terminal::Widgets::Widget:D {
            if $.parent.is-current-toplevel
            && $.parent.grid === $*TERMINAL.current-grid
            && !$.parent.?layout-error {
                note '⎙  Printing to content area: ' ~ $.gist if $!debug;
                note self.debug-grid.indent(3) if $!debug >= 2;

                my $t0 = nano;
                $.parent.print-to-content-area(self, $_) for @merged;
                self.debug-elapsed($t0, desc => 'Composite via print-to-content-area');
            }
            else {
                note '🗐  Copying to content area and dirtying parent: ' ~ $.gist if $!debug;
                note self.debug-grid.indent(3) if $!debug >= 2;

                my $t0 = nano;
                for @merged {
                    my ($x, $y, $w, $h) = $.parent.copy-to-content-area(self, $_);
                    $.parent.add-dirty-rect($x, $y, $w, $h);
                }
                self.debug-elapsed($t0, desc => 'Composite via copy-to-content-area');

                # Force compositing up to the TopLevel if $print requested
                $.parent.composite(:$print) if $print;
            }

            if $!debug >= 3 {
                note '=> Composite result:';
                note $.parent.debug-grid.indent(3);
            }
        }
        else {
            note '!  FOLLOWING OLD COMPOSITE PATH FOR ' ~ self.gist-name ~ ' WITH PARENT ' ~ $.parent.^name if $!debug;
            note self.debug-grid.indent(3) if $!debug >= 2;

            my $t0 = nano;

            # XXXX: HACK, just assumes entire composed area is dirty
            $.parent.add-dirty-rect($.x, $.y, $.w, $.h) if self.parent-dirtyable;

            # Invalidate T::P::Grid::grid-string cache
            $.grid.change-cell(0, 0, $.grid.grid[0][0]);

            callsame;

            self.debug-elapsed($t0, desc => 'Composite via Terminal-Print');
        }
    }
}


# Register this base Widget class as a buildable widget type
Terminal::Widgets::Widget.register;
