/* Clear a software rfkill block on every radio. Hardware blocks stay. */
#include <fcntl.h>
#include <string.h>
#include <unistd.h>
#include <linux/rfkill.h>

int main(void)
{
	int fd = open("/dev/rfkill", O_RDWR | O_CLOEXEC);
	struct rfkill_event ev;

	if (fd < 0)
		return 1;
	memset(&ev, 0, sizeof ev);
	ev.type = RFKILL_TYPE_ALL;
	ev.op = RFKILL_OP_CHANGE_ALL;
	ev.soft = 0;
	if (write(fd, &ev, sizeof ev) != (ssize_t)sizeof ev)
		return 2;
	return 0;
}
