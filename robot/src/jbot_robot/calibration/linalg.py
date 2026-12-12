from collections.abc import Sequence


class SingularError(ValueError):
    """The columns of the system are (nearly) linearly dependent."""


def least_squares(rows: Sequence[Sequence[float]], rhs: Sequence[float]) -> list[float]:
    """x minimising |A x - b|^2 for A = `rows`, b = `rhs`, via the normal equations.

    Adequate for the few well-scaled unknowns calibration solves; raises
    SingularError when the data cannot determine every unknown.
    """
    n = len(rows[0])
    normal = [[0.0] * (n + 1) for _ in range(n)]
    for row, b in zip(rows, rhs, strict=True):
        for i in range(n):
            if row[i] == 0:
                continue
            for j in range(n):
                normal[i][j] += row[i] * row[j]
            normal[i][n] += row[i] * b
    return _solve(normal)


def slope(xs: Sequence[float], ys: Sequence[float]) -> float:
    """Least-squares slope of ys over xs."""
    mean_x = sum(xs) / len(xs)
    mean_y = sum(ys) / len(ys)
    spread = sum((x - mean_x) ** 2 for x in xs)
    if spread == 0:
        raise SingularError("all x are equal")
    return sum((x - mean_x) * (y - mean_y) for x, y in zip(xs, ys, strict=True)) / spread


def _solve(augmented: list[list[float]]) -> list[float]:
    n = len(augmented)
    scale = max(abs(augmented[i][i]) for i in range(n))
    for column in range(n):
        pivot = max(range(column, n), key=lambda row: abs(augmented[row][column]))
        if abs(augmented[pivot][column]) <= 1e-12 * scale:
            raise SingularError(f"unknown {column} is not determined by the data")
        augmented[column], augmented[pivot] = augmented[pivot], augmented[column]
        for row in range(n):
            if row == column:
                continue
            factor = augmented[row][column] / augmented[column][column]
            for k in range(column, n + 1):
                augmented[row][k] -= factor * augmented[column][k]
    return [augmented[i][n] / augmented[i][i] for i in range(n)]
