/* SPDX-License-Identifier: Apache-2.0 OR GPL-2.0-only */
/* Copyright (C) 2026 Difan Zhang */
#ifndef _ISP_TUNING_H
#define _ISP_TUNING_H

#include "fh8626-3ad.h"

/*
 * Gain- and illuminant-scheduled ISP parameters: black level, temporal and
 * Bayer noise reduction, luma and chroma noise reduction, edge
 * enhancement, saturation, colour correction, the highlight chroma
 * threshold and the luma tone curve. Each block is optional; a block whose
 * controls the ISP does not expose is left alone.
 */
struct isp_tuning {
	int fd;
	bool have_black, have_nr3d, have_bnr, have_ccm, have_hlr;
	bool have_ynr, have_cnr, have_apc, have_sat;
	bool written;
	bool low_light;		/* low-light profile selected */
	unsigned int profile_count;
	uint32_t motion;	/* last motion level, 0..256 */
	int32_t hlr;		/* highlight chroma threshold, 10-bit luma */
	uint16_t black[4];
	int32_t nr3d[6];	/* strength, noise, shift, motion, blend, preset */
	int32_t bnr[3];		/* strength, noise, shift */
	uint16_t ynr_th[3];	/* luma NR band thresholds */
	uint16_t ynr_str[3];	/* luma NR band strengths, Q6 */
	uint16_t ynr_noise[2];	/* luma NR noise at mid-dark and mid-grey */
	int32_t cnr_str;	/* chroma NR strength */
	uint16_t cnr_th[2];	/* chroma NR thresholds, lower then upper */
	uint16_t apc_str[2];	/* edge enhancement limit, detail and edge */
	uint16_t apc_gain[2];	/* edge enhancement gain, detail and edge */
	int32_t sat;		/* saturation policy scale, Q6 */
	int32_t ccm[9];
	uint32_t ccm_weight;	/* 0..256 between the two nearest matrices */
	unsigned int ccm_a, ccm_b;
	int32_t black_fixed;
};

/*
 * What a sensor module has been measured for. Blocks it has no
 * measurements for are left at the ISP driver's defaults.
 */
#define TUNE_BLACK	(1U << 0)	/* black pedestal */
#define TUNE_GAMMA	(1U << 1)	/* luma tone curve */
#define TUNE_REST	(1U << 2)	/* noise, sharpening, saturation, colour, highlights */

struct isp_profile {
	uint32_t blocks;
	/* 12-bit pedestal for every site and gain; 0: the scheduled table */
	int32_t black_fixed;
};

int isp_tuning_init(struct isp_tuning *t, int isp_fd, const struct isp_profile *p);
/*
 * total_gain is sensor analogue gain times ISP digital gain, Q6 (64 = 1x),
 * and again the analogue gain alone. exposure_us is the sensor integration
 * time. gain_r/g/b are the current Q9 white-balance gains. motion is the
 * smoothed share of the scene in motion, 0..256.
 */
void isp_tuning_update(struct isp_tuning *t, uint32_t total_gain, uint32_t again,
		       uint32_t exposure_us, uint32_t gain_r, uint32_t gain_g,
		       uint32_t gain_b, uint32_t motion);

/*
 * Fixed overrides from the command line (-T name=value), for comparing
 * tunings on a sensor without measured tables:
 *   sat=Q6                 chroma gain scale (64 is 1.0)
 *   apc=sd,se,gd,ge        edge enhancement strength and gain, detail and
 *                          edge paths (8-bit each)
 *   ccm=c0,...,c8          colour matrix, row-major, Q9 (512 is 1.0)
 *   hlr=N                  highlight chroma suppression from luma N (0..1023)
 * An overridden block is written once and left out of the gain schedule.
 */
#define ISP_OVR_SAT	(1U << 0)
#define ISP_OVR_APC	(1U << 1)
#define ISP_OVR_CCM	(1U << 2)
#define ISP_OVR_HLR	(1U << 3)

struct isp_override {
	unsigned int mask;
	int32_t sat;
	uint16_t apc_str[2];
	uint16_t apc_gain[2];
	int32_t ccm[9];
	int32_t hlr;
};

int isp_override_parse(struct isp_override *o, const char *arg);
int isp_override_apply(int isp_fd, const struct isp_override *o);
void isp_tuning_exclude(struct isp_tuning *t, const struct isp_override *o);

#endif /* _ISP_TUNING_H */
