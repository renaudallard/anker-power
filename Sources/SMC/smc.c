/*
 * Copyright (c) 2026 Renaud Allard <renaud@allard.it>
 *
 * Redistribution and use in source and binary forms, with or without
 * modification, are permitted provided that the following conditions
 * are met:
 * 1. Redistributions of source code must retain the above copyright
 *    notice, this list of conditions and the following disclaimer.
 * 2. Redistributions in binary form must reproduce the above copyright
 *    notice, this list of conditions and the following disclaimer in the
 *    documentation and/or other materials provided with the distribution.
 *
 * THIS SOFTWARE IS PROVIDED BY THE AUTHOR AND CONTRIBUTORS ``AS IS'' AND
 * ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE
 * IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE
 * ARE DISCLAIMED. IN NO EVENT SHALL THE AUTHOR OR CONTRIBUTORS BE LIABLE
 * FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL
 * DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS
 * OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION)
 * HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT
 * LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY
 * OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF
 * SUCH DAMAGE.
 */

#include <IOKit/IOKitLib.h>

#include <math.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

#include "smc.h"

/* macOS has no public interface for this, so the numbers are not in a header. */
#define HANDLE_REQUEST	2
#define READ_VALUE	5
#define READ_KEY	8
#define READ_INFO	9

#define MAX_SENSORS	256
#define NAME(a, b, c, d) \
	((uint32_t)(a) << 24 | (uint32_t)(b) << 16 | (uint32_t)(c) << 8 | (uint32_t)(d))

struct request {
	uint32_t	key;
	struct {
		uint8_t		major, minor, build, reserved;
		uint16_t	release;
	} version;
	struct {
		uint16_t	version, length;
		uint32_t	cpu, gpu, memory;
	} limits;
	struct {
		uint32_t	size, type;
		uint8_t		attributes;
	} info;
	uint8_t		result, status, command;
	uint32_t	index;
	uint8_t		bytes[32];
};
_Static_assert(sizeof(struct request) == 80, "the driver expects 80 bytes");

struct smc {
	io_connect_t	connection;
	size_t		count;
	uint32_t	sensors[MAX_SENSORS];
};

static int
ask(io_connect_t connection, uint8_t command, struct request *request)
{
	struct request	answer;
	size_t		size = sizeof(answer);

	memset(&answer, 0, sizeof(answer));
	request->command = command;
	if (IOConnectCallStructMethod(connection, HANDLE_REQUEST, request,
	    sizeof(*request), &answer, &size) != KERN_SUCCESS || answer.result != 0)
		return -1;
	*request = answer;
	return 0;
}

static int
read_info(io_connect_t connection, uint32_t key, uint32_t *type, uint32_t *size)
{
	struct request	request = { .key = key };

	if (ask(connection, READ_INFO, &request) == -1)
		return -1;
	*type = request.info.type;
	*size = request.info.size;
	return 0;
}

static double
read_temperature(io_connect_t connection, uint32_t key)
{
	struct request	request = { .key = key };
	uint32_t	type, size;
	double		value;
	float		number;

	if (read_info(connection, key, &type, &size) == -1)
		return NAN;
	request.info.size = size;
	if (ask(connection, READ_VALUE, &request) == -1)
		return NAN;
	if (type == NAME('f', 'l', 't', ' ') && size == sizeof(number)) {
		memcpy(&number, request.bytes, sizeof(number));
		value = number;
	} else if (type == NAME('s', 'p', '7', '8') && size == 2)
		value = (int16_t)(request.bytes[0] << 8 | request.bytes[1]) / 256.0;
	else
		return NAN;
	/* A sensor that sleeps has zero or nonsense. */
	return value > 10 && value < 150 ? value : NAN;
}

#ifdef __x86_64__
/* Takes the first of the sensors on the processor that works. */
static void
find_sensors(struct smc *smc)
{
	static const uint32_t	keys[] = {
		NAME('T', 'C', '0', 'D'), NAME('T', 'C', '0', 'E'),
		NAME('T', 'C', '0', 'F'), NAME('T', 'C', '0', 'P')
	};
	size_t			i;

	for (i = 0; i < sizeof(keys) / sizeof(keys[0]) && smc->count == 0; i++)
		if (!isnan(read_temperature(smc->connection, keys[i])))
			smc->sensors[smc->count++] = keys[i];
}
#else
/* The cores have names that start with Tp or Te, and with Ts on newer chips. */
static int
is_core(uint32_t key)
{
	switch (key >> 16) {
	case 'T' << 8 | 'p':
	case 'T' << 8 | 'e':
		return 1;
	case 'T' << 8 | 's':
		return (key & 0xff) != 'P';
	default:
		return 0;
	}
}

/* The names differ between chips, so go through all there are. */
static void
find_sensors(struct smc *smc)
{
	struct request	request = { .key = NAME('#', 'K', 'E', 'Y') };
	uint32_t	count, i, size, type;

	request.info.size = sizeof(count);
	if (ask(smc->connection, READ_VALUE, &request) == -1)
		return;
	count = NAME(request.bytes[0], request.bytes[1], request.bytes[2], request.bytes[3]);
	for (i = 0; i < count && smc->count < MAX_SENSORS; i++) {
		memset(&request, 0, sizeof(request));
		request.index = i;
		if (ask(smc->connection, READ_KEY, &request) == -1 || !is_core(request.key))
			continue;
		if (read_info(smc->connection, request.key, &type, &size) == 0 &&
		    type == NAME('f', 'l', 't', ' '))
			smc->sensors[smc->count++] = request.key;
	}
}
#endif

struct smc *
smc_open(void)
{
	struct smc	*smc;
	io_iterator_t	 services;
	io_service_t	 service;

	if ((smc = calloc(1, sizeof(*smc))) == NULL)
		return NULL;
	if (IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("AppleSMC"),
	    &services) != KERN_SUCCESS) {
		free(smc);
		return NULL;
	}
	/* Some Macs have several, of which one has the sensors. */
	while (smc->count == 0 && (service = IOIteratorNext(services)) != 0) {
		if (IOServiceOpen(service, mach_task_self(), 0, &smc->connection) == KERN_SUCCESS) {
			find_sensors(smc);
			if (smc->count == 0)
				IOServiceClose(smc->connection);
		}
		IOObjectRelease(service);
	}
	IOObjectRelease(services);
	if (smc->count == 0) {
		free(smc);
		return NULL;
	}
	return smc;
}

double
smc_cpu_temperature(struct smc *smc)
{
	double	sum = 0, value;
	size_t	i, valid = 0;

	for (i = 0; i < smc->count; i++) {
		value = read_temperature(smc->connection, smc->sensors[i]);
		if (!isnan(value)) {
			sum += value;
			valid++;
		}
	}
	return valid > 0 ? sum / valid : NAN;
}

void
smc_close(struct smc *smc)
{
	IOServiceClose(smc->connection);
	free(smc);
}
