/// Zone key of the callback (`void Function()`) the send queue puts around one try: the HTTP client calls it whenever that try moves (a piece of an upload taken, an answer received), so a slow send that still moves is never cut.
const Symbol sendMovedKey = #sis.sendMoved;
