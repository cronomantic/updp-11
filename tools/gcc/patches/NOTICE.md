# The GCC patches: their licence

These patches change GCC's PDP-11 back end (`gcc/config/pdp11/`), so they are a work derived
from GCC and are under **GCC's licence, the GNU General Public License version 3 or later**
(GPL-3.0-or-later, <https://www.gnu.org/licenses/gpl-3.0.html>), not under the MIT licence of
the rest of the uPDP-11 ([LICENSE](../../../LICENSE)).

`tools/gcc/build.sh` downloads GCC and binutils from ftp.gnu.org and applies them
([docs/c.md](../../../docs/c.md)). GCC is optional: nothing else in the project depends on it.
